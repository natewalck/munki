//
//  paralleldownloads.swift
//  munki
//
//  Copyright 2026 The Munki Project. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//       https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.

import Foundation

private let display = DisplayAndLog.main

/// More would not help: URLSession opens at most six connections to a server
let MAX_CONCURRENT_DOWNLOADS = 6

/// How many installers to download at the same time. Set by the
/// MaxConcurrentDownloads preference; one at a time by default.
func maxConcurrentDownloads() -> Int {
    guard let value = pref("MaxConcurrentDownloads") else { return 1 }
    guard let count = value as? Int, count >= 0 else {
        display.warning("Ignoring invalid MaxConcurrentDownloads pref: \(value)")
        return 1
    }
    let limit = min(count, MAX_CONCURRENT_DOWNLOADS, DownloadThrottle.configured?.maxConcurrentDownloads ?? .max)
    return max(limit, 1)
}

/// Runs a section of the update check, which calls processInstall(), so that
/// what it needs is downloaded several at a time.
///
/// Whether an item can be downloaded decides what happens to the items that
/// require it, so processInstall() needs the result of each download right away.
/// To get around that, we first run the section as if every download succeeds,
/// and then do those downloads together. Usually they do all succeed, and we are
/// done. If not, we put everything back and run the section again, now with the
/// actual results. Anything we did not download is then downloaded as usual, one
/// at a time. The outcome is the same as without parallel downloads.
func processWithParallelDownloads(
    installInfo: inout InstallInfo,
    limit: Int = maxConcurrentDownloads(),
    downloads: InstallDownloads = InstallDownloads(),
    hasSpace: @escaping ParallelDownloader.SpaceCheck = hasSpaceForParallelDownload,
    process: (_ installInfo: inout InstallInfo, _ downloads: InstallDownloads) async throws -> Void
) async throws {
    guard limit > 1 else {
        try await process(&installInfo, downloads)
        return
    }

    let originalState = CheckState(installInfo)
    let downloader = ParallelDownloader(limit: limit, downloads: downloads, hasSpace: hasSpace)

    var overrides = PendingLowDataOverrides(downloads)
    try await process(&installInfo, downloader.planning(overrides))

    let plannedMessages = PlannedMessages(since: originalState.messages)
    downloader.run()
    if !downloader.allSucceeded {
        display.detail("Not all downloads succeeded. Checking what can still be installed...")
        installInfo = originalState.restore()
        // the second run will repeat most messages
        plannedMessages.remove()
        defer { plannedMessages.addMissing() }
        overrides = PendingLowDataOverrides(downloads)
        try await process(&installInfo, downloader.replaying(overrides))
    }
    overrides.commit()
    downloader.recordSpeeds(in: &installInfo)
}

/// Returns true if there is room for an item, while reservedKBytes are still to
/// be written by downloads in progress.
func hasSpaceForParallelDownload(
    _ pkginfo: PkgInfo,
    installInfo: InstallInfo,
    reservedKBytes: Int
) -> Bool {
    if let location = pkginfo.installerItemLocation,
       pathExists(getDownloadCachePath(location))
    {
        return true
    }
    return enoughDiskSpaceFor(
        pkginfo,
        installList: installInfo.managedInstalls ?? [],
        warn: false,
        // this estimate is on the high side, so don't remove precached items for it
        precaching: true,
        reservedKBytes: reservedKBytes
    )
}

/// What processInstall() changes, as it was before the first run
private struct CheckState {
    let installInfo: InstallInfo
    let messages = reportedMessages()
    private let deployments = DeploymentRecords.shared.reportEntries
    private let hasStagedOSInstaller = pathExists(stagedOSInstallerInfoPath())

    init(_ installInfo: InstallInfo) {
        self.installInfo = installInfo
        // forget what was noted before the first run
        messages.keys.forEach { _ = Report.shared.takeMessagesWhileCaching(for: $0) }
    }

    /// Puts everything but the messages back, and returns installInfo
    func restore() -> InstallInfo {
        DeploymentRecords.shared.reportEntries = deployments
        if !hasStagedOSInstaller {
            removeStagedOSInstallerInfo()
        }
        return installInfo
    }
}

/// Returns the errors and warnings in our report
private func reportedMessages() -> [String: [String]] {
    return ["Errors", "Warnings"].reduce(into: [:]) {
        $0[$1] = Report.shared.retrieve(key: $1) as? [String] ?? []
    }
}

/// The errors and warnings that the first run added to our report
private struct PlannedMessages {
    /// the range they have in each list
    private var ranges = [String: Range<Int>]()
    /// Those the second run won't repeat, because they are about something we
    /// got only once, such as a catalog. With their position in the range.
    private var unrepeated = [String: [(offset: Int, message: String)]]()

    init(since original: [String: [String]]) {
        for (key, messages) in reportedMessages() {
            let start = original[key]?.count ?? 0
            ranges[key] = start ..< max(start, messages.count)
            unrepeated[key] = Report.shared.takeMessagesWhileCaching(for: key)
                .filter { ranges[key]?.contains($0) == true }
                .map { ($0 - start, messages[$0]) }
        }
    }

    /// Removes them, and keeps the messages added after them
    func remove() {
        for (key, range) in ranges where !range.isEmpty {
            var messages = Report.shared.retrieve(key: key) as? [String] ?? []
            messages.removeSubrange(range.clamped(to: messages.indices))
            Report.shared.record(messages, to: key)
        }
    }

    /// Puts back those that the second run did not repeat, where they would
    /// have been
    func addMissing() {
        for (key, missing) in unrepeated where !missing.isEmpty {
            var messages = Report.shared.retrieve(key: key) as? [String] ?? []
            let start = ranges[key]?.lowerBound ?? 0
            for (offset, message) in missing {
                messages.insert(message, at: min(start + offset, messages.count))
            }
            Report.shared.record(messages, to: key)
        }
    }
}

/// Keeps track of the low data overrides that are used up, without removing them
/// until we know that we won't need to run again
private final class PendingLowDataOverrides {
    private let downloads: InstallDownloads
    private var used = [String]()

    init(_ downloads: InstallDownloads) {
        self.downloads = downloads
    }

    func use(_ name: String) {
        used.append(name)
    }

    func commit() {
        used.forEach(downloads.removeLowDataOverride)
    }
}

/// Collects the downloads that processInstall() asks for, and does several at a time
///
/// `@unchecked Sendable` because the threads that download only change what
/// `condition` guards. `items` doesn't change while they run.
final class ParallelDownloader: @unchecked Sendable {
    typealias SpaceCheck = (_ pkginfo: PkgInfo, _ installInfo: InstallInfo, _ reservedKBytes: Int) -> Bool

    /// What makes two downloads the same
    private struct Key: Hashable {
        let location: String?
        let hash: String?
        let completeURL: String?
        let baseURL: String?

        init(_ pkginfo: PkgInfo) {
            location = pkginfo.installerItemLocation
            hash = pkginfo.installerItemHash
            completeURL = pkginfo.packageCompleteURL
            baseURL = pkginfo.packageURL
        }

        /// the file in our cache; different downloads can have the same one
        var cacheName: String? {
            return location.map(baseName)
        }
    }

    /// `@unchecked Sendable` because the property lists in it are only read
    private struct Item: @unchecked Sendable {
        let key: Key
        let pkginfo: PkgInfo
        /// as it was when processInstall() asked for the download
        let installInfo: InstallInfo

        var kBytes: Int {
            return pkginfo.installerItemSize ?? 0
        }
    }

    private struct Download {
        /// true if it was downloaded, false if it was already cached
        let isNew: Bool
        let seconds: TimeInterval
    }

    private let limit: Int
    private let downloads: InstallDownloads
    private let hasSpace: SpaceCheck
    private var items = [Item]()

    /// guards the rest, and is signalled when a download finishes
    private let condition = NSCondition()
    private var results = [Key: Result<Download, Error>]()
    private var kBytesInProgress = [Key: Int]()
    private var fractionsDone = [Key: Double]()

    init(limit: Int, downloads: InstallDownloads, hasSpace: @escaping SpaceCheck) {
        self.limit = limit
        self.downloads = downloads
        self.hasSpace = hasSpace
    }

    /// True if every download that was asked for is now in the cache
    var allSucceeded: Bool {
        return items.allSatisfy {
            if case .success = results[$0.key] { return true }
            return false
        }
    }

    /// For the first run: notes what to download, and pretends that it succeeded
    fileprivate func planning(_ overrides: PendingLowDataOverrides) -> InstallDownloads {
        return with(overrides) { [self] pkginfo, installInfo in
            items.append(Item(key: Key(pkginfo), pkginfo: pkginfo, installInfo: installInfo))
            return false
        }
    }

    /// For the second run: returns the results we have, and downloads anything else
    fileprivate func replaying(_ overrides: PendingLowDataOverrides) -> InstallDownloads {
        return with(overrides) { [self] pkginfo, installInfo in
            switch results[Key(pkginfo)] {
            case .success:
                return false
            case let .failure(error):
                throw error
            case nil:
                return try downloads.download(pkginfo, installInfo)
            }
        }
    }

    private func with(
        _ overrides: PendingLowDataOverrides,
        download: @escaping (PkgInfo, InstallInfo) throws -> Bool
    ) -> InstallDownloads {
        var result = downloads
        result.download = download
        result.removeLowDataOverride = overrides.use
        return result
    }

    /// Does the downloads. Skips those that have to wait for another one to be
    /// processed first, that don't fit on the disk, or that we were told to stop for.
    func run() {
        var seen = Set<Key>()
        var cacheNames = Set<String?>()
        var waiting = items.filter {
            seen.insert($0.key).inserted && cacheNames.insert($0.key.cacheName).inserted
        }[...]
        guard !waiting.isEmpty else { return }
        let totalKBytes = max(waiting.map(\.kBytes).reduce(0, +), 1)
        let sizes = Dictionary(uniqueKeysWithValues: waiting.map { ($0.key, $0.kBytes) })
        if waiting.count > 1 {
            display.info("Downloading \(waiting.count) items, up to \(limit) at a time...")
        }

        var shownPercent = -1
        // how many downloads were done when the next one didn't fit on the disk
        var doneWhenFull: Int?
        condition.lock()
        defer { condition.unlock() }
        while true {
            while let item = waiting.first, kBytesInProgress.count < limit, doneWhenFull != results.count {
                let reserved = kBytesInProgress.values.reduce(0, +)
                condition.unlock()
                let isStopping = stopRequested()
                let fits = !isStopping && hasSpace(item.pkginfo, item.installInfo, reserved)
                condition.lock()
                if isStopping {
                    waiting = []
                } else if fits {
                    waiting.removeFirst()
                    start(item)
                } else if kBytesInProgress.isEmpty {
                    waiting.removeFirst()
                } else {
                    // try again when one of the others is done
                    doneWhenFull = results.count
                }
            }
            if kBytesInProgress.isEmpty, waiting.isEmpty { return }

            let done = fractionsDone.map { $1 * Double(sizes[$0] ?? 0) }.reduce(0, +)
            let percent = min(Int(done / Double(totalKBytes) * 100), 100)
            if percent != shownPercent, DisplayOptions.munkistatusoutput {
                munkiStatusPercent(percent)
            }
            shownPercent = percent

            if Thread.isMainThread {
                // let anything that is waiting for the main thread run, such as
                // our signal handlers
                condition.unlock()
                RunLoop.current.run(mode: .default, before: Date())
                condition.lock()
            }
            if !kBytesInProgress.isEmpty {
                condition.wait(until: Date(timeIntervalSinceNow: 0.1))
            }
        }
    }

    /// Starts a download in its own thread. Caller must hold the condition's lock.
    private func start(_ item: Item) {
        kBytesInProgress[item.key] = item.kBytes
        Thread.detachNewThread { [self] in
            let started = ProcessInfo.processInfo.systemUptime
            let result = Result {
                try GurlProgress.$handler.withValue({ self.update($0, for: item.key) }) {
                    try Download(
                        isNew: downloads.download(item.pkginfo, item.installInfo),
                        seconds: ProcessInfo.processInfo.systemUptime - started
                    )
                }
            }
            condition.lock()
            results[item.key] = result
            kBytesInProgress[item.key] = nil
            fractionsDone[item.key] = 1
            condition.signal()
            condition.unlock()
        }
    }

    private func update(_ progress: GurlProgress, for key: Key) {
        guard progress.percentComplete >= 0 else { return }
        condition.lock()
        fractionsDone[key] = Double(progress.percentComplete) / 100
        condition.unlock()
    }

    /// Records the speed of each download, for the InstallResults output
    fileprivate func recordSpeeds(in installInfo: inout InstallInfo) {
        guard var managedInstalls = installInfo.managedInstalls else { return }
        for item in items {
            guard case let .success(download) = results[item.key],
                  download.isNew, download.seconds > 0, item.kBytes >= 1024,
                  let index = managedInstalls.firstIndex(where: {
                      $0["installer_item"] != nil
                          && $0.name == item.pkginfo.name
                          && $0.versionToInstall == item.pkginfo.version
                  })
            else {
                continue
            }
            let kbytesPerSec = Int(Double(item.kBytes) / download.seconds)
            managedInstalls[index].downloadKbytesPerSec = kbytesPerSec
            display.detail("\(item.key.cacheName ?? "") downloaded at \(kbytesPerSec) KB/sec")
        }
        installInfo.managedInstalls = managedInstalls
    }
}
