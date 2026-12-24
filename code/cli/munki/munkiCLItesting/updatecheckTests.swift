//
//  updatecheckTests.swift
//  munkiCLItesting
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
import Testing

/// In manifestsTests because these can add errors to the shared report
extension manifestsTests {
    @Suite struct updatecheckTests {
        private func tempPath() throws -> String {
            let directory = try #require(TempDir.shared.path, "Can't get temp directory path")
            return directory + "/updatecheck-\(UUID().uuidString)"
        }

        // MARK: main manifest

        @Test func mainManifestHasNameContentsAndCatalogs() throws {
            let path = try tempPath()
            try writePlist(["catalogs": ["testing", "production"], "managed_installs": ["A"]], toFile: path)
            let manifest = try #require(readMainManifest(path: path, name: "site"))
            #expect(manifest.name == "site")
            #expect(manifest.catalogs == ["testing", "production"])
            #expect(manifest.contents["managed_installs"] as? [String] == ["A"])
        }

        @Test func mainManifestNeedsCatalogs() throws {
            let path = try tempPath()
            try writePlist(["managed_installs": ["A"]], toFile: path)
            #expect(readMainManifest(path: path, name: "site") == nil)
            try writePlist(["catalogs": [String]()], toFile: path)
            #expect(readMainManifest(path: path, name: "site") == nil)
        }

        @Test func mainManifestMustBeReadable() throws {
            #expect(try readMainManifest(path: tempPath(), name: "site") == nil)
        }

        // MARK: featured items

        @Test func featuredItemsMustBeOptionalInstalls() {
            let installInfo: PlistDict = [
                "featured_items": ["A", "B", "B"],
                "optional_installs": [["name": "A"], ["name": "C"]] as [PlistDict],
            ]
            #expect(featuredItemsNotInOptionalInstalls(installInfo) == ["B"])
            #expect(featuredItemsNotInOptionalInstalls([:]).isEmpty)
        }

        // MARK: what needs action

        private func names(_ items: [PlistDict]) -> [String] {
            return items.map { $0["name"] as? String ?? "" }
        }

        @Test func checkedItemsSortsManagedInstalls() {
            let items = CheckedItems(["managed_installs": [
                ["name": "OS", "installed": false, "installer_item": "OS.dmg", "install_type": "startosinstall"],
                ["name": "Current", "installed": true],
                ["name": "Failed", "installed": false],
                ["name": "FailedToo", "installed": false, "installer_item": ""],
                ["name": "New", "installed": false, "installer_item": "New.pkg"],
                ["name": "Unknown"],
            ] as [PlistDict]])
            #expect(names(items.managedInstalls) == ["Current", "Failed", "FailedToo", "New", "Unknown", "OS"])
            #expect(items.hasStartOSInstallItems)
            #expect(items.installedItems == ["Current"])
            #expect(names(items.problemItems) == ["Failed", "FailedToo"])
            // any installer_item counts here, even an empty one
            #expect(names(items.itemsToInstall) == ["FailedToo", "New", "OS"])
        }

        @Test func checkedItemsSortsRemovals() {
            let items = CheckedItems(["removals": [
                ["name": "Gone", "installed": false],
                ["name": "Present", "installed": true],
                ["name": "Unknown"],
            ] as [PlistDict]])
            #expect(names(items.removals) == ["Gone", "Present", "Unknown"])
            #expect(items.removedItems == ["Gone"])
            #expect(names(items.itemsToRemove) == ["Present"])
        }

        @Test func checkedItemsCanBeEmpty() {
            let items = CheckedItems([:])
            #expect(items.managedInstalls.isEmpty)
            #expect(items.problemItems.isEmpty)
            #expect(items.removals.isEmpty)
            #expect(!items.hasStartOSInstallItems)
        }

        // MARK: InstallInfo.plist

        private func modified(_ path: String) throws -> Date {
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            return try #require(attributes[.modificationDate] as? Date)
        }

        @Test func installInfoIsWrittenOnlyWhenItChanges() throws {
            let path = try tempPath()
            try writeInstallInfo(["removals": ["A"]], toFile: path)
            let longAgo = Date(timeIntervalSince1970: 1_000_000)
            try FileManager.default.setAttributes([.modificationDate: longAgo], ofItemAtPath: path)

            try writeInstallInfo(["removals": ["A"]], toFile: path)
            #expect(try modified(path) == longAgo)

            try writeInstallInfo(["removals": ["B"]], toFile: path)
            #expect(try modified(path) != longAgo)
            #expect((try readPlist(fromFile: path) as? PlistDict)?["removals"] as? [String] == ["B"])
        }

        @Test func unreadableInstallInfoIsReplaced() throws {
            let path = try tempPath()
            try "not a plist".write(toFile: path, atomically: true, encoding: .utf8)
            try writeInstallInfo(["removals": ["A"]], toFile: path)
            #expect((try readPlist(fromFile: path) as? PlistDict)?["removals"] as? [String] == ["A"])
        }
    }
}
