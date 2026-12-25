//
//  repocleanTests.swift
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

private func inventory(manifest: PlistDict = [:], _ pkgsinfo: [PlistDict]) throws -> RepoInventory {
    var inventory = RepoInventory()
    inventory.addManifestItems(ItemReference.all(inManifest: Manifest(manifest)))
    for (index, pkginfo) in pkgsinfo.enumerated() {
        try inventory.addPkginfo(#require(RepoPkginfo(
            PkgInfo(pkginfo), identifier: "pkgsinfo/\(index)", size: 100, deploymentDate: Date()
        )))
    }
    return inventory
}

private func foo(_ version: String, _ changes: PlistDict = [:]) -> PlistDict {
    let pkginfo: PlistDict = [
        "name": "Foo", "version": version, "installer_item_location": "Foo-\(version).pkg", "installer_item_size": 2,
    ]
    return pkginfo.merging(changes) { _, new in new }
}

struct repocleanTests {
    private func versionsToDelete(_ inventory: RepoInventory, keep: Int = 2) -> [String] {
        return RepoCleanPlan(inventory: inventory, keep: keep).itemsToDelete.map(\.version)
    }

    @Test func keepsLatestVersions() throws {
        let inventory = try inventory([foo("1.9"), foo("1.10"), foo("1.2"), foo("2.0")])
        #expect(versionsToDelete(inventory) == ["1.9", "1.2"])
        #expect(versionsToDelete(inventory, keep: 4).isEmpty)
    }

    @Test func keepsVersionsNamedInManifests() throws {
        let manifest: PlistDict = [
            "managed_installs": ["Foo-1.0"],
            "conditional_items": [["optional_installs": ["Foo-2.0"]]],
        ]
        let inventory = try inventory(manifest: manifest, [foo("1.0"), foo("2.0"), foo("3.0"), foo("4.0"), foo("5.0")])
        #expect(versionsToDelete(inventory) == ["3.0"])
    }

    /// Clients follow conditional_items to any depth
    @Test func keepsVersionsNamedInNestedConditions() throws {
        let inner: PlistDict = ["managed_installs": ["Foo-1.0"]]
        let middle: PlistDict = ["conditional_items": [inner], "optional_installs": ["Foo-2.0"]]
        let manifest: PlistDict = ["conditional_items": [["conditional_items": [middle]]]]
        let inventory = try inventory(manifest: manifest, [foo("1.0"), foo("2.0"), foo("3.0"), foo("4.0"), foo("5.0")])
        #expect(versionsToDelete(inventory) == ["3.0"])
    }

    @Test(arguments: [true, false])
    func keepsVersionsRequiredByOtherItems(asString: Bool) throws {
        let requires: Any = asString ? "Foo-1.0" : ["Foo-1.0"]
        let bar: PlistDict = ["name": "Bar", "version": "1", "requires": requires]
        let inventory = try inventory([foo("1.0"), foo("2.0"), foo("3.0"), foo("4.0"), bar])
        #expect(versionsToDelete(inventory) == ["2.0"])
    }

    /// Machines that aren't eligible yet still need the older versions
    @Test func unfinishedDeploymentDoesNotCount() throws {
        let deployment: PlistDict = ["deployment": ["percent": 10]]
        let inventory = try inventory([foo("1.0"), foo("2.0"), foo("3.0"), foo("4.0", deployment)])
        #expect(versionsToDelete(inventory) == ["1.0"])
    }

    @Test func differentVariantsAreCountedSeparately() throws {
        let arm: PlistDict = ["supported_architectures": ["arm64"]]
        let inventory = try inventory([foo("1.0"), foo("2.0"), foo("1.0", arm), foo("2.0", arm)])
        #expect(inventory.variants.keys.sorted() == ["name: Foo", "name: Foo\nsupported_architectures: arm64"])
        #expect(versionsToDelete(inventory).isEmpty)
    }

    @Test func doesNotDeletePkgsStillInUse() throws {
        let shared: PlistDict = ["installer_item_location": "shared.pkg"]
        var inventory = try inventory([foo("1.0", shared), foo("2.0", shared), foo("0.5"), foo("3.0")])
        inventory.addPkgs(["shared.pkg", "Foo-0.5.pkg", "Foo-3.0.pkg", "orphan.pkg"])
        let plan = RepoCleanPlan(inventory: inventory, keep: 2)
        #expect(plan.itemsToDelete.map(\.version) == ["1.0", "0.5"])
        #expect(plan.itemsToDelete.flatMap { plan.pkgsToDelete(with: $0) }.map(\.path) == ["Foo-0.5.pkg"])
        #expect(plan.orphanedPkgs == ["orphan.pkg"])
    }

    @Test func updatesAndRequirementsOfManifestItemsCountAsInManifests() throws {
        let inventory = try inventory(manifest: ["managed_installs": ["Foo"]], [
            foo("1.0", ["requires": ["Library"]]),
            ["name": "FooUpdate", "version": "1", "update_for": "Foo-1.0"],
        ])
        #expect(inventory.manifestItems == ["Foo", "Library", "FooUpdate"])
    }

    @Test func needsNameAndVersion() {
        #expect(RepoPkginfo(["name": "Foo"], identifier: "", size: 0, deploymentDate: Date()) == nil)
    }

    @Test(arguments: [
        (0, "0 bytes"), (1023, "1023 bytes"), (1024, "1.0 KB"), (1536, "1.5 KB"),
        (1024 * 1024, "1.0 MB"), (5_000_000_000, "4.7 GB"), (1 << 50, "1.0 PB"), (Int.max, "8192.0 PB"),
    ])
    func sizes(bytes: Int, expected: String) {
        #expect(humanReadable(bytes) == expected)
    }
}
