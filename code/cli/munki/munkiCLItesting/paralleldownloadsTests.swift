//
//  paralleldownloadsTests.swift
//  munkiCLItesting
//

import Foundation
import Testing

/// Stands in for the network, and notes what happens at the same time
private final class FakeServer {
    private let lock = NSLock()
    private var active = 0
    private var requested = [String]()
    private(set) var maxActive = 0
    var failing = Set<String>()
    var removedOverrides = [String]()

    var downloaded: [String] {
        lock.lock()
        defer { lock.unlock() }
        return requested
    }

    var installDownloads: InstallDownloads {
        return InstallDownloads(
            download: { [self] pkginfo, _ in
                let name = pkginfo["name"] as? String ?? ""
                lock.lock()
                active += 1
                maxActive = max(maxActive, active)
                requested.append(name)
                lock.unlock()
                Thread.sleep(forTimeInterval: 0.1)
                lock.lock()
                active -= 1
                lock.unlock()
                if failing.contains(name) {
                    throw FetchError.download(errorCode: 404, description: "not found")
                }
                return true
            },
            isCached: { _ in false },
            lowDataConnection: { false },
            maxSizeOverLowDataConnection: { -1 },
            allowLowDataOverride: { true },
            lowDataOverrides: { [] },
            removeLowDataOverride: { self.removedOverrides.append($0) }
        )
    }
}

private func pkg(_ name: String, location: String? = nil, size: Int = 2048) -> PlistDict {
    return [
        "name": name,
        "version": "1.0",
        "installer_item_location": location ?? "\(name).pkg",
        "installer_item_size": size,
    ]
}

/// Nested in the serialized suite because they share singletons with its tests
extension manifestsTests {
    struct parallelDownloadsTests {
        /// Downloads items, like a section of the update check would, and returns
        /// the resulting installInfo and the number of runs. An item is left out if
        /// its download fails.
        private func process(
            _ items: [PlistDict],
            server: FakeServer,
            limit: Int,
            hasSpace: @escaping ParallelDownloader.SpaceCheck = { _, _, _ in true }
        ) async throws -> (installInfo: PlistDict, runs: Int) {
            var installInfo: PlistDict = ["managed_installs": [["name": "Earlier"]]]
            var runs = 0
            try await processWithParallelDownloads(
                installInfo: &installInfo,
                limit: limit,
                downloads: server.installDownloads,
                hasSpace: hasSpace
            ) { installInfo, downloads in
                runs += 1
                for item in items {
                    downloads.removeLowDataOverride(item["name"] as? String ?? "")
                    guard (try? downloads.download(item, installInfo)) != nil else { continue }
                    var managedInstalls = installInfo["managed_installs"] as? [PlistDict] ?? []
                    managedInstalls.append([
                        "name": item["name"] ?? "",
                        "version_to_install": "1.0",
                        "installer_item": baseName(item["installer_item_location"] as? String ?? ""),
                    ])
                    installInfo["managed_installs"] = managedInstalls
                }
            }
            return (installInfo, runs)
        }

        private func names(_ installInfo: PlistDict) -> [String] {
            return (installInfo["managed_installs"] as? [PlistDict] ?? []).map { $0["name"] as? String ?? "" }
        }

        @Test func limitOfOneDownloadsInOrder() async throws {
            let server = FakeServer()
            let (installInfo, runs) = try await process([pkg("a"), pkg("b"), pkg("c")], server: server, limit: 1)
            #expect(runs == 1)
            #expect(server.maxActive == 1)
            #expect(server.downloaded == ["a", "b", "c"])
            #expect(names(installInfo) == ["Earlier", "a", "b", "c"])
        }

        @Test func downloadsAtMostTheLimitAtOnce() async throws {
            let server = FakeServer()
            let items = ["a", "b", "c", "d", "e", "f"].map { pkg($0) }
            let (installInfo, runs) = try await process(items, server: server, limit: 3)
            #expect(runs == 1)
            #expect(server.maxActive == 3)
            #expect(server.downloaded.sorted() == ["a", "b", "c", "d", "e", "f"])
            #expect(names(installInfo) == ["Earlier", "a", "b", "c", "d", "e", "f"])
            let speeds = (installInfo["managed_installs"] as? [PlistDict] ?? []).compactMap {
                $0["download_kbytes_per_sec"] as? Int
            }
            #expect(speeds.count == 6)
            #expect(speeds.allSatisfy { $0 > 0 })
        }

        /// After a failure we start over from the original installInfo, with the
        /// downloads we have
        @Test func failureRunsAgainWithActualResults() async throws {
            let server = FakeServer()
            server.failing = ["b"]
            let (installInfo, runs) = try await process([pkg("a"), pkg("b"), pkg("c")], server: server, limit: 3)
            #expect(runs == 2)
            #expect(server.downloaded.sorted() == ["a", "b", "c"])
            #expect(names(installInfo) == ["Earlier", "a", "c"])
            #expect(server.removedOverrides == ["a", "b", "c"])
        }

        /// The same download for two items is done once
        @Test func sameDownloadIsDoneOnce() async throws {
            let server = FakeServer()
            let items = [pkg("a", location: "same.pkg"), pkg("b", location: "same.pkg")]
            let (installInfo, runs) = try await process(items, server: server, limit: 3)
            #expect(runs == 1)
            #expect(server.downloaded == ["a"])
            #expect(names(installInfo) == ["Earlier", "a", "b"])
        }

        /// Different downloads that are cached under the same name can't run together
        @Test func sameCacheNameIsDownloadedInOrder() async throws {
            let server = FakeServer()
            let items = [pkg("a", location: "one/same.pkg"), pkg("b", location: "two/same.pkg"), pkg("c")]
            let (installInfo, runs) = try await process(items, server: server, limit: 3)
            #expect(runs == 2)
            #expect(server.downloaded.last == "b")
            #expect(server.downloaded.sorted() == ["a", "b", "c"])
            #expect(names(installInfo) == ["Earlier", "a", "b", "c"])
        }

        /// Downloads in progress count as space in use, and an item that doesn't
        /// fit next to them waits for them
        @Test func waitsForSpace() async throws {
            let server = FakeServer()
            let items = ["a", "b", "c", "d"].map { pkg($0, size: 1000) }
            let (installInfo, runs) = try await process(items, server: server, limit: 4) { _, _, reserved in
                reserved + 1000 <= 2000
            }
            #expect(runs == 1)
            #expect(server.maxActive == 2)
            #expect(names(installInfo) == ["Earlier", "a", "b", "c", "d"])
        }

        /// An item that doesn't fit at all gets the normal download and its error handling
        @Test func itemWithoutSpaceIsDownloadedNormally() async throws {
            let server = FakeServer()
            let items = [pkg("a"), pkg("huge", size: 1_000_000), pkg("b")]
            let (installInfo, runs) = try await process(items, server: server, limit: 3) { item, _, _ in
                item["installer_item_size"] as? Int ?? 0 < 1_000_000
            }
            #expect(runs == 2)
            #expect(server.downloaded.last == "huge")
            #expect(names(installInfo) == ["Earlier", "a", "huge", "b"])
        }

        @Test func nothingToDownload() async throws {
            let server = FakeServer()
            let (installInfo, runs) = try await process([], server: server, limit: 3)
            #expect(runs == 1)
            #expect(names(installInfo) == ["Earlier"])
        }

        /// Each download gets at least the lowest usable share of the speed limit
        @Test func speedLimitLimitsDownloadsAtOnce() {
            #expect(DownloadThrottle(kBytesPerSecond: 128)?.maxConcurrentDownloads == 1)
            #expect(DownloadThrottle(kBytesPerSecond: 600)?.maxConcurrentDownloads == 4)
            #expect(DownloadThrottle(kBytesPerSecond: 1)?.maxConcurrentDownloads == 1)
        }
    }
}
