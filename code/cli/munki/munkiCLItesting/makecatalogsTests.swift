//
//  makecatalogsTests.swift
//  munki
//
//  Copyright 2024-2026 The Munki Project. All rights reserved.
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
import Testing

/// Keeps its items in memory, and has no paths, like a repo plugin for a web server
final class InMemoryRepo: Repo {
    var items = [String: Data]()

    init(_: String) throws {}

    init(_ plists: [String: Any]) throws {
        items = try plists.mapValues { try $0 as? Data ?? plistToData($0) }
    }

    func list(_ kind: String) async throws -> [String] {
        return items.keys.filter { $0.hasPrefix(kind + "/") }.map { String($0.dropFirst(kind.count + 1)) }.sorted()
    }

    func get(_ identifier: String) async throws -> Data {
        guard let data = items[identifier] else { throw MunkiError("No \(identifier)") }
        return data
    }

    func get(_: String, toFile _: String) async throws {
        throw MunkiError("Not supported")
    }

    func put(_ identifier: String, content: Data) async throws {
        items[identifier] = content
    }

    func put(_: String, fromFile _: String) async throws {
        throw MunkiError("Not supported")
    }

    func delete(_ identifier: String) async throws {
        items[identifier] = nil
    }

    func pathFor(_: String) -> String? {
        return nil
    }

    func plist(_ identifier: String) throws -> [PlistDict]? {
        return try items[identifier].flatMap { try readPlist(fromData: $0) as? [PlistDict] }
    }
}

struct catalogEncoderTests {
    private let items: [PlistDict] = [
        ["name": "A", "nested": ["list": [1, 2.5, true], "empty": [String: Any]()], "none": [String]()],
        ["name": "B & <C>", "date": Date(timeIntervalSince1970: 1_700_000_000), "data": Data(repeating: 7, count: 200)],
        [:],
        ["script": "#!/bin/sh\n\techo ']]>' \"é日本\"\n", "big": UInt64.max, "negative": -1],
    ]

    /// Clients and other tools read these files, so they must not change
    @Test(arguments: 0 ... 4)
    func matchesEncodingTheWholeCatalog(count: Int) throws {
        let catalog = Array(items.prefix(count))
        let encoder = try CatalogEncoder()
        let encoded = try encoder.catalog(fromEncodedItems: catalog.map { try encoder.encodeItem($0) })
        #expect(try encoded == plistToData(catalog))
    }
}

struct repoPkgsIndexTests {
    @Test func findsPkgs() {
        let index = RepoPkgsIndex(["apps/Foo.pkg", "Bar.pkg", "BAR.pkg"])
        #expect(index.find("apps/Foo.pkg") == .exact)
        #expect(index.find("Apps/foo.PKG") == .differentCase("apps/Foo.pkg"))
        // the first match in the list is the one we report
        #expect(index.find("bar.pkg") == .differentCase("Bar.pkg"))
        #expect(index.find("Foo.pkg") == .missing)
    }
}

struct makecatalogsTests {
    private func makecatalogs(
        _ plists: [String: Any], options: MakeCatalogOptions = MakeCatalogOptions()
    ) async throws -> (repo: InMemoryRepo, maker: CatalogsMaker) {
        let repo = try InMemoryRepo(plists)
        var maker = try await CatalogsMaker(repo: repo, options: options)
        await maker.makecatalogs()
        return (repo, maker)
    }

    @Test func copiesUnknownKeysButNotNotesOrPrivateKeys() async throws {
        let (repo, maker) = try await makecatalogs([
            "pkgsinfo/a": [
                "name": "A", "catalogs": ["testing"], "installer_type": "nopkg",
                "my_custom_key": ["_kept": 1, "notes": "kept"],
                "requires": "a plain string",
                "notes": "secret", "_metadata": ["a": 1],
            ] as PlistDict,
        ])
        let expected: PlistDict = [
            "name": "A", "catalogs": ["testing"], "installer_type": "nopkg",
            "my_custom_key": ["_kept": 1, "notes": "kept"],
            "requires": "a plain string",
        ]
        for catalog in ["all", "testing"] {
            let items = try #require(try repo.plist("catalogs/\(catalog)"))
            #expect(items.count == 1)
            #expect(items[0] as NSDictionary == expected as NSDictionary)
        }
        #expect(maker.errors.isEmpty)
        #expect(maker.warnings.isEmpty)
    }

    @Test func keepsPkginfoOrderAndRemovesOldCatalogs() async throws {
        var plists: [String: Any] = ["catalogs/stale": [String]()]
        for index in 10 ..< 60 {
            plists["pkgsinfo/\(index)"] = [
                "name": "Item\(index)", "catalogs": ["testing"], "installer_type": "nopkg",
            ] as PlistDict
        }
        let (repo, _) = try await makecatalogs(plists)
        let names = try repo.plist("catalogs/testing")?.map { $0["name"] as? String }
        #expect(names == (10 ..< 60).map { "Item\($0)" })
        #expect(repo.items["catalogs/stale"] == nil)
    }

    @Test func skipsItemsWithMissingPkgsUnlessForced() async throws {
        let plists: [String: Any] = [
            "pkgsinfo/a": ["name": "A", "catalogs": ["testing"], "installer_item_location": "gone.pkg"] as PlistDict,
        ]
        let warning = "WARNING: pkgsinfo/a refers to missing installer item: gone.pkg"

        let (repo, maker) = try await makecatalogs(plists)
        #expect(try repo.plist("catalogs/all")?.isEmpty == true)
        #expect(repo.items["catalogs/testing"] == nil)
        #expect(maker.warnings == [warning])

        let (forcedRepo, forcedMaker) = try await makecatalogs(plists, options: MakeCatalogOptions(force: true))
        #expect(try forcedRepo.plist("catalogs/testing")?.count == 1)
        #expect(forcedMaker.warnings == [warning])
    }

    @Test func checksHashes() async throws {
        let pkg = Data("pkg".utf8)
        let (repo, maker) = try await makecatalogs([
            "pkgs/a.pkg": pkg,
            "pkgsinfo/bad": [
                "name": "Bad", "catalogs": ["testing"],
                "installer_item_location": "a.pkg", "installer_item_hash": "wrong",
            ] as PlistDict,
            "pkgsinfo/good": [
                "name": "Good", "catalogs": ["testing"],
                "installer_item_location": "a.pkg", "installer_item_hash": sha256hash(data: pkg),
            ] as PlistDict,
        ], options: MakeCatalogOptions(checkHashes: true))
        #expect(try repo.plist("catalogs/all")?.map { $0["name"] as? String } == ["Good"])
        #expect(maker.warnings.count == 1)
        #expect(maker.warnings.first?.contains("does not match actual file hash") == true)
    }

    @Test func oneBadPkginfoDoesNotStopTheRest() async throws {
        let (repo, maker) = try await makecatalogs([
            "pkgsinfo/a": Data("not a plist".utf8),
            "pkgsinfo/b": ["catalogs": ["testing"]],
            "pkgsinfo/c": ["name": "C", "installer_type": "nopkg", "catalogs": ["testing", "Testing"]] as PlistDict,
            "icons/C.png": Data("icon".utf8),
        ])
        #expect(maker.errors.count == 1)
        #expect(maker.warnings.first == "WARNING: pkgsinfo/b is missing name key")
        #expect(maker.warnings.last?.contains("differ only by case") == true)
        #expect(try repo.plist("catalogs/Testing")?.count == 1)
        let hashes = try readPlist(fromData: #require(repo.items["icons/_icon_hashes.plist"])) as? [String: String]
        #expect(hashes == ["C.png": sha256hash(data: Data("icon".utf8))])
    }
}
