//
//  catalogsTests.swift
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

private let first = "catalogs_tests_1"
private let second = "catalogs_tests_2"
private let both = [first, second]

/// Replaces all catalogs, since analyzeInstalledPkgs() looks at all of them
private func seedCatalogs(_ firstItems: [PlistDict], _ secondItems: [PlistDict] = []) {
    MachineFacts.shared.facts = ["os_vers": "15.0", "arch": "arm64", "munki_version": "7.5.0"]
    Catalogs.shared.db = [:]
    Catalogs.shared.set(first, to: makeCatalogDB(firstItems))
    Catalogs.shared.set(second, to: makeCatalogDB(secondItems))
}

private func item(_ name: String, _ version: String = "1.0", _ extra: PlistDict = [:]) -> PlistDict {
    return ["name": name, "version": version].merging(extra) { _, new in new }
}

private func receipts(_ pkgids: String..., version: String = "1.0") -> PlistDict {
    return ["receipts": pkgids.map { ["packageid": $0, "version": version] }]
}

private func versions(_ items: [PlistDict]) -> [String] {
    return items.map { $0["version"] as? String ?? "" }
}

/// These share singletons with the tests in manifestsTests, so they're nested in that
/// serialized suite.
extension manifestsTests {
    struct CatalogLookupTests {
        private func detail(_ name: String, version: String = "", in catalogs: [String] = both) async -> String? {
            let pkginfo = await getItemDetail(
                name, catalogList: catalogs, version: version, suppressWarnings: true
            )
            return pkginfo.map { "\($0["name"] ?? "") \($0["version"] ?? "")" }
        }

        // MARK: getItemDetail

        @Test func findsLatestVersion() async {
            seedCatalogs([item("Firefox", "1.9"), item("Firefox", "1.10"), item("Firefox", "1.2"), item("Zoom", "5")])
            #expect(await detail("Firefox") == "Firefox 1.10")
            #expect(await detail("Slack") == nil)
        }

        @Test func findsRequestedVersion() async {
            seedCatalogs([item("Firefox", "2.0.0"), item("Firefox", "1.5")])
            #expect(await detail("Firefox", version: "1.5") == "Firefox 1.5")
            // trailing zeros don't matter, and the item's own version is returned
            for name in ["Firefox-2.0", "Firefox--2.0", "Firefox--2.0.0.0.0"] {
                #expect(await detail(name) == "Firefox 2.0.0")
            }
            #expect(await detail("Firefox--3.0") == nil)
        }

        @Test func earlierCatalogWins() async {
            seedCatalogs([item("Firefox", "1.0")], [item("Firefox", "2.0"), item("Zoom", "5")])
            #expect(await detail("Firefox") == "Firefox 1.0")
            #expect(await detail("Firefox", in: [second, first]) == "Firefox 2.0")
            #expect(await detail("Zoom") == "Zoom 5")
            #expect(await detail("Zoom", in: ["missing_catalog", second]) == "Zoom 5")
        }

        @Test func skipsItemsThisMachineCannotUse() async {
            seedCatalogs(
                [
                    item("Firefox", "4", ["minimum_os_version": "99.0"]),
                    item("Firefox", "3", ["supported_architectures": ["x86_64"]]),
                    item("Firefox", "2", ["minimum_munki_version": "99"]),
                    item("Zoom", "5", ["maximum_os_version": "14.0"]),
                ],
                [item("Firefox", "1"), item("Zoom", "4")]
            )
            #expect(await detail("Firefox") == "Firefox 1")
            #expect(await detail("Zoom") == "Zoom 4")
            #expect(await detail("Zoom", in: [first]) == nil)
        }

        @Test func matchesNamesInAnyUnicodeForm() async {
            seedCatalogs([item("Cafe\u{301}")])
            #expect(await detail("Caf\u{e9}") != nil)
        }

        @Test func ignoresItemsWithoutNameOrVersion() async {
            seedCatalogs([["name": "Firefox"], ["version": "3"], item("Firefox", "1.0")])
            #expect(await detail("Firefox") == "Firefox 1.0")
        }

        // MARK: getAllItemsWithName

        @Test func allItemsAreSortedNewestFirst() {
            seedCatalogs(
                [item("Firefox", "1.9"), item("Zoom")],
                [item("Firefox", "1.2"), item("Firefox", "1.10")]
            )
            #expect(versions(getAllItemsWithName("Firefox", catalogList: both)) == ["1.10", "1.9", "1.2"])
            // a version in the name is ignored
            #expect(versions(getAllItemsWithName("Firefox--1.2", catalogList: [first])) == ["1.9"])
            #expect(getAllItemsWithName("Slack", catalogList: both).isEmpty)
        }

        @Test func allItemsOmitsOnlyExactDuplicates() {
            let firefox = item("Firefox", "1.0", ["installs": [["path": "/a"]], "RestartAction": "None"])
            seedCatalogs(
                [firefox, firefox, item("Firefox", "latest")],
                [firefox, item("Firefox", "1.0", ["category": "Browsers"])]
            )
            #expect(getAllItemsWithName("Firefox", catalogList: [first]).count == 1)
            #expect(versions(getAllItemsWithName("Firefox", catalogList: both)) == ["1.0", "1.0"])
        }

        // MARK: lookForUpdatesFor

        @Test func findsUpdates() {
            seedCatalogs(
                [
                    item("A", "1", ["update_for": ["Firefox", "Zoom"]]),
                    item("A", "2", ["update_for": ["Firefox"]]),
                    item("B", "1", ["update_for": "Firefox"]),
                    item("C", "1", ["update_for": ["Firefox-1.0"]]),
                    item("D", "1", ["update_for": ["Firefox--1.0", "Firefox-1.0"]]),
                    // no version, so it can't be looked up, but it's still an update
                    ["name": "E", "update_for": ["Firefox"]],
                    item("F", "1", ["update_for": [1, "Firefox"]]),
                ],
                [item("G", "1", ["update_for": ["Firefox"]])]
            )
            #expect(lookForUpdatesFor("Firefox", catalogList: [first]).sorted() == ["A", "B", "E"])
            #expect(lookForUpdatesFor("Firefox", catalogList: both).sorted() == ["A", "B", "E", "G"])
            #expect(lookForUpdatesFor("Zoom", catalogList: both) == ["A"])
            #expect(lookForUpdatesFor("Slack", catalogList: both).isEmpty)
            #expect(lookForUpdatesFor("Firefox", catalogList: ["missing_catalog"]).isEmpty)
            #expect(lookForUpdatesForName("Firefox", version: "1.0", catalogList: both).sorted() == ["C", "D"])
        }

        // MARK: getAutoRemovalItems

        @Test func findsAutoRemovalItems() {
            seedCatalogs(
                [
                    item("A", "1", ["autoremove": true]),
                    item("A", "2", ["autoremove": true]),
                    item("B", "1", ["autoremove": false]),
                    item("C", "1", ["autoremove": true]),
                    item("D", "1", ["autoremove": true]),
                    item("E", "1", ["autoremove": true]),
                ]
            )
            #expect(getAutoRemovalItems(installInfo: [:], catalogList: [first]).sorted() == ["A", "C", "D", "E"])
            let installInfo: PlistDict = [
                "processed_installs": ["C--1"],
                "managed_installs": [["name": "D"]],
                "processed_uninstalls": ["E"],
            ]
            #expect(getAutoRemovalItems(installInfo: installInfo, catalogList: [first]) == ["A"])
        }
    }

    // MARK: analyzeInstalledPkgs

    /// What we think is installed, going by package receipts
    struct AnalyzeInstalledPkgsTests {
        private struct Analysis {
            let installed: Set<String>
            let receipts: [String: Set<String>]
            let references: [String: Set<String>]
        }

        private func analyze(_ installedPkgs: [String: String]) async -> Analysis {
            let realReceipts = Receipts.shared.receipts
            defer { Receipts.shared.receipts = realReceipts }
            Receipts.shared.receipts = installedPkgs
            let result = await analyzeInstalledPkgs()
            return Analysis(
                installed: Set(result["installed_names"] as? [String] ?? []),
                receipts: (result["receipts_for_name"] as? [String: [String]] ?? [:]).mapValues(Set.init),
                references: (result["pkg_references"] as? [String: [String]] ?? [:]).mapValues(Set.init)
            )
        }

        @Test func allReceiptsPresentMeansInstalled() async {
            seedCatalogs([item("A", "1", receipts("a1", "a2"))], [item("B", "1", receipts("b1"))])
            // versions don't matter
            let analysis = await analyze(["a1": "9", "a2": "9", "other": "1"])
            #expect(analysis.installed == ["A"])
            #expect(analysis.receipts == ["A": ["a1", "a2"]])
            #expect(analysis.references == ["a1": ["A"], "a2": ["A"]])
        }

        @Test func partlyPresentCountsOnlyWithAUniqueReceipt() async {
            seedCatalogs([
                item("Whole", "1", receipts("shared")),
                // has shared, which others have too
                item("Shares", "1", receipts("shared", "missing1")),
                // has unique, which no other item has
                item("Unique", "1", receipts("shared", "unique", "missing2")),
                // these two have only each other's receipt
                item("Pair1", "1", receipts("pair", "missing3")),
                item("Pair2", "1", receipts("pair", "missing4")),
            ])
            let analysis = await analyze(["shared": "1.0", "unique": "1.0", "pair": "7.7"])
            #expect(analysis.installed == ["Whole", "Unique"])
            #expect(analysis.references == ["shared": ["Whole", "Unique"], "unique": ["Unique"]])
            #expect(analysis.receipts["Shares"] == ["shared"])
        }

        /// A package that isn't matched to any installed item goes to the item with the best
        /// matching version
        @Test func orphanGoesToTheOnlyItemWithAMatchingVersion() async {
            seedCatalogs([
                item("Office2016", "16", receipts("office", "missing1", version: "16.1")),
                item("Office2011", "14", receipts("office", "missing2", version: "14.1")),
            ])
            let analysis = await analyze(["office": "14.7.2"])
            #expect(analysis.installed == ["Office2011"])
            #expect(analysis.references == ["office": ["Office2011"]])
        }

        @Test func receiptsOfAllVersionsAreCombined() async {
            seedCatalogs(
                [item("A", "1", receipts("a1")), item("A", "2", receipts("a2"))],
                [item("A", "3", receipts("a3"))]
            )
            #expect(await analyze(["a1": "1.0"]).receipts == ["A": ["a1"]])
            #expect(await analyze(["a1": "1.0", "a2": "1.0", "a3": "1.0"]).receipts == ["A": ["a1", "a2", "a3"]])
        }

        @Test func unusableReceiptsAreIgnored() async {
            seedCatalogs([
                item("NoReceipts"),
                // nothing to look for, so nothing is missing
                item("NoVersion", "1", ["receipts": [["packageid": "a1"]]]),
                item("A", "1", ["receipts": [["packageid": "a1"], ["packageid": "a2", "version": "1"]]]),
            ])
            let analysis = await analyze(["a1": "1", "a2": "1"])
            #expect(analysis.installed == ["NoVersion", "A"])
            #expect(analysis.receipts == ["A": ["a2"]])
        }

        @Test func followsChangesToReceiptsAndCatalogs() async {
            seedCatalogs([item("A", "1", receipts("a1"))])
            #expect(await analyze(["x": "1"]).installed.isEmpty)
            #expect(await analyze(["a1": "1"]).installed == ["A"])
            #expect(await analyze(["a1": "1"]).installed == ["A"])
            Catalogs.shared.set(second, to: makeCatalogDB([item("B", "1", receipts("a1"))]))
            #expect(await analyze(["a1": "1"]).installed == ["A", "B"])
        }
    }
}
