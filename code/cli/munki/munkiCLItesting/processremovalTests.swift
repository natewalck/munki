//
//  processremovalTests.swift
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

private let first = "removal_tests_1"
private let second = "removal_tests_2"
private let both = [first, second]
private let installedPath = "/bin/ls"
private let missingPath = "/private/tmp/munki-removal-tests-does-not-exist"

/// Replaces all catalogs, since receipts are matched to the items in all of them
private func seedCatalogs(_ firstItems: [PlistDict], _ secondItems: [PlistDict] = []) {
    MachineFacts.shared.facts = ["os_vers": "15.0", "arch": "arm64", "munki_version": "7.5.0"]
    Catalogs.shared.db = [:]
    Catalogs.shared.set(first, to: makeCatalogDB(firstItems))
    Catalogs.shared.set(second, to: makeCatalogDB(secondItems))
}

/// An installed item that a script can remove
private func item(_ name: String, _ version: String = "1.0", _ extra: PlistDict = [:]) -> PlistDict {
    let pkginfo: PlistDict = [
        "name": name,
        "version": version,
        "installs": [["type": "file", "path": installedPath]],
        "uninstallable": true,
        "uninstall_method": "uninstall_script",
        "uninstall_script": "#!/bin/sh\nexit 0",
    ]
    return pkginfo.merging(extra) { _, new in new }
}

private var notInstalled: PlistDict { ["installs": [["type": "file", "path": missingPath]]] }

/// An item whose receipts tell whether it's installed and what to remove
private func packageItem(_ name: String, _ pkgids: String...) -> PlistDict {
    return item(name, "1.0", [
        "uninstall_method": "removepackages",
        "receipts": pkgids.map { ["packageid": $0, "version": "1.0"] },
    ])
}

private func removals(_ installInfo: PlistDict) -> [PlistDict] {
    return installInfo["removals"] as? [PlistDict] ?? []
}

private func names(_ installInfo: PlistDict) -> [String] {
    return removals(installInfo).map { $0["name"] as? String ?? "" }
}

private func processedUninstalls(_ installInfo: PlistDict) -> [String] {
    return installInfo["processed_uninstalls"] as? [String] ?? []
}

private func expectSame(_ actual: PlistDict, _ expected: PlistDict) {
    #expect(actual.keys.sorted() == expected.keys.sorted())
    #expect(NSDictionary(dictionary: actual).isEqual(to: expected))
}

/// These pin what processRemoval() does today, including behavior that looks odd, so that it can
/// be restructured safely. They share singletons with the tests in manifestsTests, so they're
/// nested in that serialized suite.
extension manifestsTests {
    struct ProcessRemovalTests {
        private func remove(
            _ name: String,
            from catalogs: [String] = both,
            installInfo: PlistDict = [:],
            download: RemovalDownload = { _, _ in throw FetchError.download(errorCode: -1, description: "unexpected") }
        ) async -> (Bool, PlistDict) {
            var installInfo = InstallInfo(installInfo)
            let result = await processRemoval(
                name, catalogList: catalogs, installInfo: &installInfo, download: download
            )
            return (result, installInfo.plist)
        }

        private func withReceipts<T>(_ pkgids: [String], _ body: () async throws -> T) async rethrows -> T {
            let realReceipts = Receipts.shared.receipts
            defer { Receipts.shared.receipts = realReceipts }
            Receipts.shared.receipts = Dictionary(uniqueKeysWithValues: pkgids.map { ($0, "1.0") })
            return try await body()
        }

        // MARK: items processed earlier, not found, or not installed

        @Test func itemToInstallIsNotRemoved() async {
            seedCatalogs([item("Firefox")])
            for processed in ["Firefox", "Firefox--2.0"] {
                let earlier: PlistDict = ["processed_installs": [processed]]
                let (result, installInfo) = await remove("Firefox", installInfo: earlier)
                #expect(!result)
                expectSame(installInfo, earlier)
            }
        }

        @Test func itemAlreadyProcessedForRemovalSucceeds() async {
            seedCatalogs([item("Firefox")])
            let earlier: PlistDict = ["processed_uninstalls": ["Firefox"]]
            for name in ["Firefox", "Firefox--1.0", "apps/Firefox"] {
                let (result, installInfo) = await remove(name, installInfo: earlier)
                #expect(result)
                expectSame(installInfo, earlier)
            }
        }

        @Test func itemNotInCatalogsFails() async {
            seedCatalogs([])
            for name in ["Firefox", "Firefox--1.0"] {
                let (result, installInfo) = await remove(name)
                #expect(!result)
                expectSame(installInfo, ["processed_uninstalls": ["Firefox"]])
            }
        }

        @Test func itemNotInstalledIsRecordedAsRemoved() async {
            seedCatalogs([item("Firefox", "1.0", notInstalled), item("Zoom", "1.0", ["OnDemand": true])])
            for name in ["Firefox", "Zoom"] {
                let (result, installInfo) = await remove("\(name)--1.0")
                #expect(result)
                expectSame(installInfo, [
                    "processed_uninstalls": [name],
                    "removals": [["name": name, "installed": false]],
                ])
            }
        }

        @Test func removesTheVersionThatIsInstalled() async {
            seedCatalogs([item("Firefox", "3.0", notInstalled), item("Firefox", "1.0")], [item("Firefox", "2.0")])
            let (_, latest) = await remove("Firefox")
            #expect(removals(latest).first?["installed_version"] as? String == "2.0")
            let (_, fromFirst) = await remove("Firefox", from: [first])
            #expect(removals(fromFirst).first?["installed_version"] as? String == "1.0")
            // a requested version has to match
            let (result, requested) = await remove("Firefox--3.0")
            #expect(result)
            #expect(removals(requested).first?["installed"] as? Bool == false)
        }

        // MARK: the removal record

        @Test func removalRecord() async throws {
            let copied: PlistDict = [
                "RestartAction": "RequireLogout",
                "RestartActionForUninstall": "None",
                "blocking_applications": ["Firefox.app"],
                "blocking_applications_manual_quit_only": true,
                "installs": [["type": "file", "path": installedPath]],
                "requires": ["Fonts"],
                "update_for": ["Browsers"],
                "preuninstall_script": "#!/bin/sh\nexit 1",
                "postuninstall_script": "#!/bin/sh\nexit 2",
                "uninstall_script": "#!/bin/sh\nexit 3",
                "uninstall_method": "uninstall_script",
                "category": "Browsers",
                "developer": "Mozilla",
                "icon_name": "Firefox.png",
                "display_name": "Mozilla Firefox",
            ]
            seedCatalogs([item("Firefox", "2.0", copied.merging([
                "description": "A browser",
                "installer_item_size": 100,
                "notes": "not copied",
            ]) { _, new in new })])
            let (result, installInfo) = await remove("Firefox")
            #expect(result)
            #expect(processedUninstalls(installInfo) == ["Firefox"])
            #expect(removals(installInfo).count == 1)
            try expectSame(#require(removals(installInfo).first), copied.merging([
                "name": "Firefox",
                "description": "Will be removed.",
                "installed": true,
                "installed_version": "2.0",
            ]) { _, new in new })
        }

        @Test func unattendedUninstall() async {
            let cases: [(PlistDict, Bool?)] = [
                ([:], true),
                (["RestartAction": "None"], true),
                (["RestartAction": "RequireRestart"], nil),
                (["RestartAction": "RequireRestart", "RestartActionForUninstall": "None"], true),
                (["RestartActionForUninstall": "RequireLogout"], nil),
            ]
            for key in ["unattended_uninstall", "forced_uninstall"] {
                for (extra, expected) in cases {
                    seedCatalogs([item("Firefox", "1.0", extra.merging([key: true]) { _, new in new })])
                    let (_, installInfo) = await remove("Firefox")
                    #expect(names(installInfo) == ["Firefox"])
                    #expect(removals(installInfo).first?["unattended_uninstall"] as? Bool == expected)
                }
            }
        }

        @Test func appleItems() async {
            let apple: PlistDict = ["installs": [["path": installedPath, "CFBundleIdentifier": "com.apple.Safari"]]]
            seedCatalogs([
                item("Safari", "1.0", apple),
                item("Mail", "1.0", apple.merging(["apple_item": false]) { _, new in new }),
            ])
            let (_, safari) = await remove("Safari")
            #expect(removals(safari).first?["apple_item"] as? Bool == true)
            let (_, mail) = await remove("Mail")
            #expect(removals(mail).first?["apple_item"] as? Bool == false)
        }

        // MARK: uninstall methods

        @Test func itemThatCannotBeRemovedFails() async {
            let cases: [PlistDict] = [
                ["uninstallable": false],
                ["uninstall_method": ""],
                ["uninstall_method": "AdobeSetup"],
                ["uninstall_method": "remove_app"],
                ["uninstall_method": "remove_profile"],
                ["uninstall_method": missingPath],
                // these lack what the method needs
                ["uninstall_method": "remove_copied_items"],
                ["uninstall_script": 1],
                ["uninstall_method": "uninstall_package"],
            ]
            for extra in cases {
                seedCatalogs([item("Firefox", "1.0", extra)])
                let (result, installInfo) = await remove("Firefox")
                #expect(!result, "\(extra)")
                #expect(removals(installInfo).isEmpty, "\(extra)")
                #expect(processedUninstalls(installInfo) == ["Firefox"])
            }
        }

        @Test func removeCopiedItems() async {
            let copied = [["destination_path": "/Applications", "source_item": "Firefox.app"]]
            seedCatalogs([item("Firefox", "1.0", ["uninstall_method": "remove_copied_items", "items_to_copy": copied])])
            let (result, installInfo) = await remove("Firefox")
            #expect(result)
            let record = removals(installInfo).first
            #expect(record?["uninstall_method"] as? String == "remove_copied_items")
            #expect(record?["items_to_remove"] as? [[String: String]] == copied)
        }

        @Test func uninstallPackageIsDownloaded() async {
            let uninstaller: PlistDict = [
                "uninstall_method": "uninstall_package",
                "uninstaller_item_location": "apps/RemoveFirefox.pkg",
            ]
            seedCatalogs([item("Firefox", "1.0", uninstaller), item("Fonts", "1.0", uninstaller.merging(["requires": ["Firefox"]]) { _, new in new })])
            var downloaded = [String]()
            let (result, installInfo) = await remove("Firefox") { pkginfo, _ in
                downloaded.append(pkginfo.name ?? "")
                return true
            }
            #expect(result)
            #expect(downloaded == ["Fonts", "Firefox"])
            #expect(removals(installInfo).map { $0["uninstaller_item"] as? String } == ["RemoveFirefox.pkg", "RemoveFirefox.pkg"])

            for error in [FetchError.verification, FetchError.download(errorCode: -1, description: "no space")] {
                let (failed, unchanged) = await remove("Firefox", from: [first]) { _, _ in throw error }
                #expect(!failed)
                #expect(removals(unchanged).isEmpty)
            }
        }

        @Test func localExecutable() async {
            seedCatalogs([item("Firefox", "1.0", ["uninstall_method": installedPath])])
            let (result, installInfo) = await remove("Firefox")
            #expect(result)
            #expect(removals(installInfo).first?["uninstall_method"] as? String == installedPath)
        }

        @Test func removesOnlyPackagesNoOtherItemUses() async {
            seedCatalogs([packageItem("A", "a1", "shared", "a2"), packageItem("B", "b1", "shared")])
            await withReceipts(["a1", "a2", "b1", "shared"]) {
                let (result, installInfo) = await remove("A")
                #expect(result)
                #expect((removals(installInfo).first?["packages"] as? [String])?.sorted() == ["a1", "a2"])
            }
            // the ones that are installed
            await withReceipts(["a1"]) {
                let (result, installInfo) = await remove("A")
                #expect(result)
                #expect(removals(installInfo).first?["packages"] as? [String] == ["a1"])
            }
        }

        @Test func failsIfOtherItemsUseAllPackages() async {
            seedCatalogs([packageItem("A", "shared"), packageItem("B", "shared")])
            await withReceipts(["shared"]) {
                let (result, installInfo) = await remove("A")
                #expect(!result)
                #expect(removals(installInfo).isEmpty)
            }
        }

        // MARK: items that require this one

        @Test func itemsThatRequireThisOneAreRemovedFirst() async {
            seedCatalogs(
                [
                    item("Firefox"),
                    item("ByName", "1.0", ["requires": ["Fonts", "Firefox"]]),
                    item("ByVersion", "1.0", ["requires": ["Firefox-1.0"]]),
                    item("Indirect", "1.0", ["requires": ["ByName"]]),
                    item("OtherVersion", "1.0", ["requires": ["Firefox--2.0"]]),
                    item("NotInstalled", "1.0", notInstalled.merging(["requires": ["Firefox"]]) { _, new in new }),
                    item("NotAList", "1.0", ["requires": "Firefox"]),
                ],
                [item("InSecond", "1.0", ["requires": ["Firefox--1.0"]])]
            )
            let (result, installInfo) = await remove("Firefox")
            #expect(result)
            #expect(names(installInfo) == ["Indirect", "ByName", "ByVersion", "InSecond", "Firefox"])
            #expect(processedUninstalls(installInfo) == ["Firefox", "ByName", "Indirect", "ByVersion", "InSecond"])

            let (_, firstOnly) = await remove("Firefox", from: [first, "missing_catalog"])
            #expect(names(firstOnly) == ["Indirect", "ByName", "ByVersion", "Firefox"])
        }

        /// Only the first item with a name is checked, whichever version is installed
        @Test func onlyFirstVersionOfARequiringItemCounts() async {
            seedCatalogs(
                [
                    item("Firefox"),
                    item("Addon", "2.0"),
                    item("Addon", "1.0", ["requires": ["Firefox"]]),
                ],
                [item("Addon", "3.0", ["requires": ["Firefox"]])]
            )
            let (result, installInfo) = await remove("Firefox")
            #expect(result)
            #expect(names(installInfo) == ["Firefox"])
        }

        @Test func failsIfARequiringItemCannotBeRemoved() async {
            seedCatalogs(
                [
                    item("Firefox"),
                    item("Before", "1.0", ["requires": ["Firefox"]]),
                    item("Stuck", "1.0", ["requires": ["Firefox"], "uninstallable": false]),
                    item("After", "1.0", ["requires": ["Firefox"]]),
                ],
                [item("After", "2.0"), item("InSecond", "1.0", ["requires": ["Firefox"]])]
            )
            let (result, installInfo) = await remove("Firefox")
            #expect(!result)
            // the rest of that catalog is skipped, but not the next catalog
            #expect(names(installInfo) == ["Before", "InSecond"])
        }

        @Test func failsIfARequiringItemWillBeInstalled() async {
            seedCatalogs([item("Firefox"), item("Addon", "1.0", ["requires": ["Firefox"]])])
            let (result, installInfo) = await remove("Firefox", installInfo: ["processed_installs": ["Addon"]])
            #expect(!result)
            #expect(removals(installInfo).isEmpty)
        }

        // MARK: updates

        @Test func updatesAreRemovedFirst() async {
            seedCatalogs(
                [
                    item("Firefox"),
                    item("ByName", "1.0", ["update_for": ["Firefox"]]),
                    item("ByString", "1.0", ["update_for": "Firefox-1.0"]),
                    item("OtherVersion", "1.0", ["update_for": ["Firefox--2.0"]]),
                    // this doesn't keep the main item from being removed
                    item("Stuck", "1.0", ["update_for": ["Firefox"], "uninstallable": false]),
                ],
                [item("InSecond", "1.0", ["update_for": ["Firefox--1.0"]])]
            )
            let (result, installInfo) = await remove("Firefox")
            #expect(result)
            #expect(names(installInfo).last == "Firefox")
            #expect(names(installInfo).dropLast().sorted() == ["ByName", "ByString", "InSecond"])
            #expect(processedUninstalls(installInfo).sorted() == ["ByName", "ByString", "Firefox", "InSecond", "Stuck"])
        }
    }
}
