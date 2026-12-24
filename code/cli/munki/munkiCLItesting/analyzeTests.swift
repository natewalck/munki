//
//  analyzeTests.swift
//  munkiCLItesting
//
//  Created by Greg Neagle on 5/4/25.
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

struct assistedQuitMetadataTests {
    @Test func copiesLaunchArguments() {
        let pkginfo: PlistDict = [
            "blocking_applications_with_launch_args": [
                "Google Chrome.app": [
                    "--restore-last-session",
                    "--profile-directory=Profile With Spaces",
                ],
            ],
        ]
        var processedItem = PlistDict()

        copyAssistedQuitMetadata(from: pkginfo, to: &processedItem)

        let launchArguments = processedItem["blocking_applications_with_launch_args"] as? PlistDict
        #expect(launchArguments?["Google Chrome.app"] as? [String] == [
            "--restore-last-session",
            "--profile-directory=Profile With Spaces",
        ])
    }

    @Test func copiesAllAssistedQuitMetadata() {
        let pkginfo: PlistDict = [
            "blocking_applications_manual_quit_only": true,
            "blocking_applications_quit_script": "#!/bin/sh\nexit 0",
            "blocking_applications_with_launch_args": [
                "Google Chrome.app": ["--restore-last-session"],
            ],
        ]
        var processedItem = PlistDict()

        copyAssistedQuitMetadata(from: pkginfo, to: &processedItem)

        #expect(processedItem["blocking_applications_manual_quit_only"] as? Bool == true)
        #expect(processedItem["blocking_applications_quit_script"] as? String == "#!/bin/sh\nexit 0")
        let launchArguments = processedItem["blocking_applications_with_launch_args"] as? PlistDict
        #expect(launchArguments?["Google Chrome.app"] as? [String] == ["--restore-last-session"])
    }

    @Test func ignoresAbsentMetadata() {
        var processedItem: PlistDict = ["name": "GoogleChrome"]

        copyAssistedQuitMetadata(from: [:], to: &processedItem)

        #expect(processedItem["blocking_applications_with_launch_args"] == nil)
        #expect(processedItem["name"] as? String == "GoogleChrome")
    }
}

struct blockingApplicationsForItemTests {
    @Test func combinesExplicitBlockerSources() {
        let pkginfo: PlistDict = [
            "blocking_applications": ["Firefox.app", "Google Chrome.app"],
            "blocking_applications_with_launch_args": [
                "Google Chrome.app": ["--restore-last-session"],
                "Safari.app": [],
            ],
        ]

        #expect(blockingApplicationsForItem(pkginfo) == [
            "Firefox.app",
            "Google Chrome.app",
            "Safari.app",
        ])
    }

    @Test func malformedArgumentsStillDeclareBlocker() {
        let pkginfo: PlistDict = [
            "blocking_applications_with_launch_args": [
                "Google Chrome.app": "--restore-last-session",
            ],
        ]

        #expect(blockingApplicationsForItem(pkginfo) == ["Google Chrome.app"])
    }

    @Test func explicitBlockersSuppressInstallsInference() {
        let pkginfo: PlistDict = [
            "blocking_applications_with_launch_args": [
                "Google Chrome.app": ["--restore-last-session"],
            ],
            "installs": [[
                "type": "application",
                "path": "/Applications/Safari.app",
            ]],
        ]

        #expect(blockingApplicationsForItem(pkginfo) == ["Google Chrome.app"])
    }

    @Test func infersBlockersWhenExplicitSourcesAreAbsent() {
        let pkginfo: PlistDict = [
            "installs": [[
                "type": "application",
                "path": "/Applications/Safari.app",
            ]],
        ]

        #expect(blockingApplicationsForItem(pkginfo) == ["Safari.app"])
    }

    @Test func emptyExplicitSourceSuppressesInstallsInference() {
        let pkginfo: PlistDict = [
            "blocking_applications_with_launch_args": [:],
            "installs": [[
                "type": "application",
                "path": "/Applications/Safari.app",
            ]],
        ]

        #expect(blockingApplicationsForItem(pkginfo).isEmpty)
    }

    @Test func invalidConfiguredBlockersAllowInstallsInference() {
        let pkginfo: PlistDict = [
            "blocking_applications_with_launch_args": ["Google Chrome.app"],
            "installs": [[
                "type": "application",
                "path": "/Applications/Safari.app",
            ]],
        ]

        #expect(blockingApplicationsForItem(pkginfo) == ["Safari.app"])
    }
}

struct shouldDeferDownloadForLowDataTests {
    /// Not on a low data connection: never defer, even a large "never" item
    @Test func notOnLowDataNeverDefers() {
        let pkginfo: PlistDict = ["download_on_low_data": "never"]
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 999_999,
            onLowDataConnection: false, maxSizeOverLowDataConnection: 1
        ) == false)
    }

    /// download_on_low_data "always" does not defer when the threshold is positive
    @Test func alwaysDoesNotDefer() {
        let pkginfo: PlistDict = ["download_on_low_data": "always"]
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 999_999,
            onLowDataConnection: true, maxSizeOverLowDataConnection: 1
        ) == false)
    }

    /// download_on_low_data "never" always defers on a low data connection
    @Test func neverDefers() {
        let pkginfo: PlistDict = ["download_on_low_data": "never"]
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 1,
            onLowDataConnection: true, maxSizeOverLowDataConnection: 1
        ) == true)
    }

    /// a negative threshold disables low-data deferrals
    @Test func autoThresholdDisabledDownloads() {
        let pkginfo: PlistDict = ["download_on_low_data": "auto"]
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 999_999,
            onLowDataConnection: true, maxSizeOverLowDataConnection: -1
        ) == false)
    }

    /// a negative threshold disables even explicit low-data pkginfo rules
    @Test func disabledThresholdIgnoresNever() {
        let pkginfo: PlistDict = ["download_on_low_data": "never"]
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 999_999,
            onLowDataConnection: true, maxSizeOverLowDataConnection: -1
        ) == false)
    }

    /// a zero threshold defers auto/default downloads
    @Test func zeroThresholdDefersAutoDownloads() {
        let pkginfo: PlistDict = ["download_on_low_data": "auto"]
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 1,
            onLowDataConnection: true, maxSizeOverLowDataConnection: 0
        ) == true)
    }

    /// download_on_low_data "always" can override a zero threshold
    @Test func alwaysOverridesZeroThreshold() {
        let pkginfo: PlistDict = ["download_on_low_data": "always"]
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 1,
            onLowDataConnection: true, maxSizeOverLowDataConnection: 0
        ) == false)
    }

    /// auto, item larger than the threshold, defers
    @Test func autoOverThresholdDefers() {
        let pkginfo: PlistDict = ["download_on_low_data": "auto"]
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 250_001,
            onLowDataConnection: true, maxSizeOverLowDataConnection: 250_000
        ) == true)
    }

    /// auto, item at or under the threshold, downloads
    @Test func autoUnderThresholdDownloads() {
        let pkginfo: PlistDict = ["download_on_low_data": "auto"]
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 250_000,
            onLowDataConnection: true, maxSizeOverLowDataConnection: 250_000
        ) == false)
    }

    /// An absent key is treated as auto (follows the threshold)
    @Test func absentKeyFollowsThreshold() {
        let pkginfo = PlistDict()
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 300_000,
            onLowDataConnection: true, maxSizeOverLowDataConnection: 250_000
        ) == true)
    }

    /// An unrecognized value is treated as auto (follows the threshold)
    @Test func unknownValueFollowsThreshold() {
        let pkginfo: PlistDict = ["download_on_low_data": "bogus"]
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 100,
            onLowDataConnection: true, maxSizeOverLowDataConnection: 250_000
        ) == false)
    }

    /// A reached force_install_after_date wins over "never"
    @Test func passedDeadlineDownloads() {
        let pkginfo: PlistDict = [
            "download_on_low_data": "never",
            "force_install_after_date": Date(timeIntervalSinceNow: -86400),
        ]
        #expect(shouldDeferDownloadForLowData(
            pkginfo, installerItemSize: 999_999,
            onLowDataConnection: true, maxSizeOverLowDataConnection: 0
        ) == false)
    }
}

struct itemInInstallInfoTests {
    let installInfo: [PlistDict] = [
        ["name": "Firefox",
         "installed": true,
         "installed_version": "100.0"],
        ["name": "GoogleChrome",
         "version_to_install": "200.0"],
    ]

    /// Tests that given item is *not* in the list as expected
    @Test func itemIsNotInInstallInfo() {
        let item: PlistDict = ["name": "NotAnApp"]
        #expect(itemInInstallInfo(item, theList: installInfo) == false)
    }

    /// Tests that given item *is*  in the list as expected
    @Test func itemIsInInstallInfo() {
        let item: PlistDict = ["name": "Firefox"]
        #expect(itemInInstallInfo(item, theList: installInfo) == true)
    }

    /// Tests that the given item is in the list as the same version or higher as expected
    @Test func itemInInstallInfoIsSameOrNewer() {
        let testVersion = "98.0"
        let item: PlistDict = ["name": "Firefox", "version": testVersion]
        #expect(itemInInstallInfo(item, theList: installInfo, version: testVersion) == true)
    }

    /// Tests that the given item is in the list but is a lower version as expected
    @Test func itemInInstallInfoIsNotSameOrNewer() {
        let testVersion = "101.0"
        let item: PlistDict = ["name": "Firefox", "version": testVersion]
        #expect(itemInInstallInfo(item, theList: installInfo, version: testVersion) == false)
    }

    /// Tests that the given item is in the list (as not yet installed) as the same version or higher as expected
    @Test func notInstalledItemInInstallInfoIsSameOrNewer() {
        let testVersion = "199.0"
        let item: PlistDict = ["name": "GoogleChrome", "version": testVersion]
        #expect(itemInInstallInfo(item, theList: installInfo, version: testVersion) == true)
    }

    /// Tests that the given item is in the list (as not yet installed) but is a lower version as expected
    @Test func notInstalledItemInInstallInfoIsNotSameOrNewer() {
        let testVersion = "201.0"
        let item: PlistDict = ["name": "GoogleChrome", "version": testVersion]
        #expect(itemInInstallInfo(item, theList: installInfo, version: testVersion) == false)
    }
}

struct isAppleItemTests {
    /// startosinstall items should return true
    @Test func startOSinstallItemReturnsTrue() {
        let item: PlistDict = [
            "name": "Foo",
            "version": "1.2.3",
            "installer_type": "startosinstall",
        ]
        #expect(isAppleItem(item) == true)
    }

    /// non startosinstall items should return false
    @Test func nonStartOSinstallItemReturnsFalse() {
        let item: PlistDict = [
            "name": "Foo",
            "version": "1.2.3",
            "installer_type": "",
            "installs": [
                ["CFBundleIdentifier": "com.foo.bar"],
            ],
            "receipts": [
                ["packageid": "com.foo.bar"],
            ],
        ]
        #expect(isAppleItem(item) == false)
    }

    /// Item with an apple pkg receipt should return true
    @Test func appleReceiptReturnsTrue() {
        let item: PlistDict = [
            "name": "Foo",
            "version": "1.2.3",
            "receipts": [
                ["packageid": "com.apple.foo"],
            ],
        ]
        #expect(isAppleItem(item) == true)
    }

    /// Item with an installs item containing an Apple bundle identifier should return true
    @Test func appleInstallsItemReturnsTrue() {
        let item: PlistDict = [
            "name": "Foo",
            "version": "1.2.3",
            "installs": [
                ["CFBundleIdentifier": "com.apple.bar"],
            ],
            "receipts": [
                ["packageid": "com.foo.bar"],
            ],
        ]
        #expect(isAppleItem(item) == true)
    }
}

struct alreadyProcessedTests {
    let installInfo: PlistDict = [
        "managed_installs": [
            ["name": "Firefox",
             "installed": true,
             "installed_version": "100.0"],
            ["name": "GoogleChrome",
             "version_to_install": "200.0"],
        ],
        "optional_installs": ["Slack", "Zoom"],
    ]

    /// Tests that alreadyProcessed() returns expected results
    @Test func itemInInstallInfoAsExpected() {
        #expect(alreadyProcessed("Firefox", installInfo: installInfo, sections: ["managed_installs", "optional_installs"]) == true)
        #expect(alreadyProcessed("Firefox", installInfo: installInfo, sections: ["managed_installs"]) == true)
        #expect(alreadyProcessed("GoogleChrome", installInfo: installInfo, sections: ["managed_installs"]) == true)
        #expect(alreadyProcessed("Slack", installInfo: installInfo, sections: ["managed_installs"]) == false)
        #expect(alreadyProcessed("Firefox", installInfo: installInfo, sections: ["optional_installs"]) == false)
        #expect(alreadyProcessed("Slack", installInfo: installInfo, sections: ["optional_installs"]) == true)
        #expect(alreadyProcessed("Zoom", installInfo: installInfo, sections: ["optional_installs"]) == true)
        #expect(alreadyProcessed("Zoom", installInfo: installInfo, sections: ["managed_uninstalls"]) == false)
    }
}

// MARK: processInstall

private let testCatalogs = ["analyze_tests"]
private let installedPath = "/bin/ls"
private let missingPath = "/private/tmp/munki-analyze-tests-does-not-exist"
/// Some version is on disk, but not this one: the file exists with a different checksum.
private let otherVersionInstalls: [PlistDict] = [
    ["type": "file", "path": installedPath, "md5checksum": "00000000000000000000000000000000"],
]

private func seedCatalog(_ items: [PlistDict]) {
    MachineFacts.shared.facts = ["os_vers": "15.0", "arch": "arm64", "munki_version": "7.5.0"]
    Catalogs.shared.set(testCatalogs[0], to: makeCatalogDB(items))
}

/// A nopkg item, so nothing downloads. It's "installed" if its path exists.
private func item(
    _ name: String,
    _ version: String = "1.0",
    path: String = missingPath,
    extra: PlistDict = [:]
) -> PlistDict {
    let pkginfo: PlistDict = [
        "name": name,
        "version": version,
        "installer_type": "nopkg",
        "installs": [["type": "file", "path": path]],
    ]
    return pkginfo.merging(extra) { _, new in new }
}

/// An item with something to download.
private func pkgItem(
    _ name: String,
    _ version: String = "1.0",
    location: String? = nil,
    extra: PlistDict = [:]
) -> PlistDict {
    var pkginfo = item(name, version, extra: extra)
    pkginfo["installer_type"] = nil
    pkginfo["installer_item_location"] = location
    return pkginfo
}

private func managedInstalls(_ installInfo: PlistDict) -> [PlistDict] {
    return installInfo["managed_installs"] as? [PlistDict] ?? []
}

private func names(_ installInfo: PlistDict) -> [String] {
    return managedInstalls(installInfo).map { $0["name"] as? String ?? "" }
}

private func processedInstalls(_ installInfo: PlistDict) -> [String] {
    return installInfo["processed_installs"] as? [String] ?? []
}

/// The only managed_installs record with this name
private func record(_ installInfo: PlistDict, _ name: String) throws -> PlistDict {
    let records = managedInstalls(installInfo).filter { $0["name"] as? String == name }
    #expect(records.count == 1)
    return try #require(records.first)
}

private func expectSame(_ actual: PlistDict, _ expected: PlistDict) {
    #expect(actual.keys.sorted() == expected.keys.sorted())
    #expect(NSDictionary(dictionary: actual).isEqual(to: expected))
}

/// These pin what processInstall() does today, including behavior that looks odd, so that it can
/// be restructured safely. They share singletons with the tests in manifestsTests, so they're
/// nested in that serialized suite.
extension manifestsTests {
    struct ProcessInstallTests {
        private func install(
            _ name: String,
            installInfo: PlistDict = [:],
            isManagedUpdate: Bool = false,
            isOptionalInstall: Bool = false
        ) async -> (Bool, PlistDict) {
            var installInfo = installInfo
            let result = await processInstall(
                name,
                catalogList: testCatalogs,
                installInfo: &installInfo,
                isManagedUpdate: isManagedUpdate,
                isOptionalInstall: isOptionalInstall
            )
            return (result, installInfo)
        }

        // MARK: items processed earlier or not found

        @Test func itemAlreadyProcessedForInstallSucceeds() async {
            seedCatalog([])
            let earlier: PlistDict = ["processed_installs": ["Firefox"]]
            for name in ["Firefox", "Firefox--2.0", "apps/Firefox"] {
                let (result, installInfo) = await install(name, installInfo: earlier)
                #expect(result)
                expectSame(installInfo, earlier)
            }
        }

        @Test func itemAlreadyProcessedForUninstallFails() async {
            seedCatalog([item("Firefox")])
            let earlier: PlistDict = ["processed_uninstalls": ["Firefox"]]
            let (result, installInfo) = await install("Firefox", installInfo: earlier)
            #expect(!result)
            expectSame(installInfo, earlier)
        }

        @Test func itemNotInCatalogsFailsAndIsNotRecorded() async {
            seedCatalog([])
            let (result, installInfo) = await install("Firefox")
            #expect(!result)
            #expect(installInfo.isEmpty)
        }

        @Test func managedUpdateIsNotAddedToProcessedInstalls() async {
            seedCatalog([item("Firefox")])
            let (result, installInfo) = await install("Firefox", isManagedUpdate: true)
            #expect(result)
            #expect(names(installInfo) == ["Firefox"])
            #expect(processedInstalls(installInfo).isEmpty)

            // it's found in managed_installs the second time
            let (secondResult, secondInstallInfo) = await install("Firefox", installInfo: installInfo)
            #expect(secondResult)
            #expect(names(secondInstallInfo) == ["Firefox"])
            #expect(processedInstalls(secondInstallInfo).isEmpty)
        }

        // MARK: items that need to be installed

        @Test func pendingInstallRecord() async throws {
            let copied: PlistDict = [
                "installer_type": "nopkg",
                "installs": [["type": "file", "path": missingPath]],
                "force_install_after_date": Date(timeIntervalSince1970: 4_000_000_000),
                "RestartAction": "RequireLogout",
                "blocking_applications": ["Firefox.app"],
                "blocking_applications_manual_quit_only": true,
                "preinstall_script": "#!/bin/sh\nexit 0",
                "postinstall_script": "#!/bin/sh\nexit 0",
                "category": "Browsers",
                "developer": "Mozilla",
                "icon_name": "Firefox.png",
                "icon_hash": "abc",
                "localized_strings": ["fr": ["display_name": "Le Firefox"]],
                "OnDemand": true,
                "precache": true,
            ]
            let pkginfo = copied.merging([
                "name": "Firefox",
                "version": "2.0",
                "display_name": "Mozilla Firefox",
                "description": "A browser",
                "installer_item_size": 100,
                "installed_size": 500,
                "uninstall_method": "removepackages",
                "notes": "not copied",
            ]) { _, new in new }
            seedCatalog([pkginfo])

            let (result, installInfo) = await install("Firefox")

            #expect(result)
            #expect(processedInstalls(installInfo) == ["Firefox"])
            try expectSame(record(installInfo, "Firefox"), copied.merging([
                "name": "Firefox",
                "display_name": "Mozilla Firefox",
                "description": "A browser",
                "installed": false,
                "version_to_install": "2.0",
                "installer_item": "packageless_install",
                "installer_item_size": 100,
                // the installer size and not the pkginfo's installed_size
                "installed_size": 100,
            ]) { _, new in new })
        }

        @Test func pendingInstallRecordDefaults() async throws {
            seedCatalog([item("Firefox")])
            let (_, installInfo) = await install("Firefox")
            try expectSame(record(installInfo, "Firefox"), [
                "name": "Firefox",
                "display_name": "Firefox",
                "description": "",
                "installed": false,
                "version_to_install": "1.0",
                "installer_item": "packageless_install",
                "installer_item_size": 0,
                "installed_size": 0,
                "installer_type": "nopkg",
                "installs": [["type": "file", "path": missingPath]],
            ])
        }

        @Test func unattendedInstall() async throws {
            for key in ["unattended_install", "forced_install"] {
                for extra in [[key: true], [key: true, "RestartAction": "None"]] as [PlistDict] {
                    seedCatalog([item("Firefox", extra: extra)])
                    let (_, installInfo) = await install("Firefox")
                    #expect(try record(installInfo, "Firefox")["unattended_install"] as? Bool == true)
                }
                seedCatalog([item("Firefox", extra: [key: true, "RestartAction": "RequireRestart"])])
                let (_, installInfo) = await install("Firefox")
                #expect(try record(installInfo, "Firefox")["unattended_install"] == nil)
            }
        }

        @Test func appleItemIsMarkedUnlessThePkginfoSaysOtherwise() async throws {
            let apple: PlistDict = [
                "installs": [["type": "file", "path": missingPath, "CFBundleIdentifier": "com.apple.foo"]],
            ]
            seedCatalog([item("Foo", extra: apple)])
            let (_, marked) = await install("Foo")
            #expect(try record(marked, "Foo")["apple_item"] as? Bool == true)

            seedCatalog([item("Foo", extra: apple.merging(["apple_item": false]) { _, new in new })])
            let (_, notMarked) = await install("Foo")
            #expect(try record(notMarked, "Foo")["apple_item"] as? Bool == false)
        }

        @Test func optionalInstallOnlyKeepsForceDateWhenUpdating() async throws {
            let forced: PlistDict = ["force_install_after_date": Date(timeIntervalSince1970: 4_000_000_000)]
            seedCatalog([
                item("New", extra: forced.merging(["requires": ["NewRequirement"]]) { _, new in new }),
                item("NewRequirement", extra: forced),
                item("Update", extra: forced.merging(["installs": otherVersionInstalls]) { _, new in new }),
            ])

            let (_, new) = await install("New", isOptionalInstall: true)
            #expect(try record(new, "New")["force_install_after_date"] == nil)
            #expect(try record(new, "NewRequirement")["force_install_after_date"] == nil)

            let (_, update) = await install("Update", isOptionalInstall: true)
            #expect(try record(update, "Update")["force_install_after_date"] != nil)

            let (_, managed) = await install("New")
            #expect(try record(managed, "New")["force_install_after_date"] != nil)
        }

        // MARK: items that are already installed

        @Test func installedRecord() async throws {
            seedCatalog([item("Firefox", "2.0", path: installedPath, extra: [
                "display_name": "Mozilla Firefox",
                "developer": "Mozilla",
                "category": "not copied",
                "installer_item_size": 100,
                "installed_size": 500,
            ])])
            let (result, installInfo) = await install("Firefox")
            #expect(result)
            #expect(processedInstalls(installInfo) == ["Firefox"])
            try expectSame(record(installInfo, "Firefox"), [
                "name": "Firefox",
                "display_name": "Mozilla Firefox",
                "description": "",
                "developer": "Mozilla",
                "installed": true,
                "installed_version": "2.0",
                "installed_size": 500,
            ])
        }

        @Test func installedSizeFallsBackToInstallerSize() async throws {
            seedCatalog([item("Firefox", path: installedPath, extra: ["installer_item_size": 100])])
            let (_, installInfo) = await install("Firefox")
            #expect(try record(installInfo, "Firefox")["installed_size"] as? Int == 100)
        }

        @Test func newerInstalledVersionIsRecorded() async throws {
            let bundle = FileManager.default.temporaryDirectory
                .appendingPathComponent("analyze-\(UUID().uuidString).bundle")
            let contents = bundle.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: bundle) }
            try writePlist(
                ["CFBundleShortVersionString": "3.0"],
                toFile: contents.appendingPathComponent("Info.plist").path
            )
            let installs: PlistDict = [
                "installs": [["type": "bundle", "path": bundle.path, "CFBundleShortVersionString": "2.0"]],
            ]

            seedCatalog([item("Firefox", "2.0", extra: installs)])
            let (_, known) = await install("Firefox")
            #expect(try record(known, "Firefox")["installed_version"] as? String == "3.0")

            // the installed version can't be found if no installs item has the pkginfo's version
            seedCatalog([item("Firefox", "2.5", extra: installs)])
            let (_, unknown) = await install("Firefox")
            #expect(try record(unknown, "Firefox")["installed_version"] as? String == "(newer than 2.5)")
        }

        // MARK: required items

        @Test func requiredItemsAreProcessedFirst() async throws {
            seedCatalog([
                item("Top", extra: ["requires": ["First", "Second"]]),
                item("First", extra: ["requires": "Nested"]), // a string is allowed too
                item("Second", path: installedPath),
                item("Nested"),
            ])
            let (result, installInfo) = await install("Top")
            #expect(result)
            #expect(names(installInfo) == ["Nested", "First", "Second", "Top"])
            #expect(processedInstalls(installInfo) == ["Nested", "First", "Second", "Top"])
            #expect(try record(installInfo, "Top")["requires"] as? [String] == ["First", "Second"])
        }

        @Test func missingRequirementBlocksInstall() async throws {
            seedCatalog([
                item("Top", extra: ["requires": ["Missing", "Present"], "display_name": "The Top"]),
                item("Present"),
            ])
            let (result, installInfo) = await install("Top")
            #expect(!result)
            // the other requirements are still processed
            #expect(names(installInfo) == ["Present", "Top"])
            #expect(processedInstalls(installInfo) == ["Present"])
            try expectSame(record(installInfo, "Top"), [
                "name": "Top",
                "display_name": "The Top",
                "description": "",
                "installed": false,
                "note": "Can't install The Top because could not verify all other items it requires are or will be installed.",
            ])

            // with no version_to_install, a blocked item is recorded again each time it's processed
            let (secondResult, secondInstallInfo) = await install("Top", installInfo: installInfo)
            #expect(!secondResult)
            #expect(names(secondInstallInfo) == ["Present", "Top", "Top"])
        }

        @Test func missingRequirementDoesNotMatterIfInstalled() async throws {
            seedCatalog([item("Top", path: installedPath, extra: ["requires": ["Missing"]])])
            let (result, installInfo) = await install("Top")
            #expect(result)
            #expect(try record(installInfo, "Top")["installed"] as? Bool == true)
            #expect(try record(installInfo, "Top")["note"] == nil)
            #expect(processedInstalls(installInfo) == ["Top"])
        }

        // MARK: updates for an item

        /// The order that updates are processed in isn't defined.
        private func updatesProcessed(for name: String, path: String) async -> Set<String> {
            seedCatalog([
                item("Firefox", "2.0", path: path),
                item("Firefox", "1.0", path: path),
                item("AnyVersion", extra: ["update_for": ["Firefox"]]),
                item("OneHyphen", extra: ["update_for": ["Firefox-2.0"]]),
                item("TwoHyphens", extra: ["update_for": "Firefox--2.0"]),
                item("OldVersion", extra: ["update_for": ["Firefox--1.0"]]),
            ])
            let (result, installInfo) = await install(name)
            #expect(result)
            #expect(names(installInfo).first == "Firefox")
            #expect(processedInstalls(installInfo).last == "Firefox")
            return Set(names(installInfo).dropFirst())
        }

        @Test func updatesAreProcessedAfterTheItem() async {
            for path in [missingPath, installedPath] {
                #expect(await updatesProcessed(for: "Firefox", path: path) == ["AnyVersion", "OneHyphen", "TwoHyphens"])
                #expect(await updatesProcessed(for: "Firefox--2.0", path: path) == ["OneHyphen", "TwoHyphens"])
                #expect(await updatesProcessed(for: "Firefox--1.0", path: path) == ["OldVersion"])
            }
        }

        @Test func failedUpdateDoesNotFailTheItem() async {
            seedCatalog([
                item("Firefox"),
                item("Update", extra: ["update_for": ["Firefox"], "requires": ["Missing"]]),
            ])
            let (result, installInfo) = await install("Firefox")
            #expect(result)
            #expect(names(installInfo) == ["Firefox", "Update"])
            #expect(processedInstalls(installInfo) == ["Firefox"])
        }

        /// An update for an installed item is treated like the item itself, but an update for an
        /// item that needs to be installed is treated like a managed install.
        @Test func onlyUpdatesForInstalledItemsInheritOptions() async throws {
            for (path, inherits) in [(installedPath, true), (missingPath, false)] {
                seedCatalog([
                    item("Firefox", path: path),
                    item("Update", extra: [
                        "update_for": ["Firefox"],
                        "force_install_after_date": Date(timeIntervalSince1970: 4_000_000_000),
                    ]),
                ])
                let (_, managedUpdate) = await install("Firefox", isManagedUpdate: true)
                #expect(processedInstalls(managedUpdate) == (inherits ? [] : ["Update"]))

                let (_, optionalInstall) = await install("Firefox", isOptionalInstall: true)
                let forceDate = try record(optionalInstall, "Update")["force_install_after_date"]
                #expect((forceDate == nil) == inherits)
            }
        }

        // MARK: failed downloads

        /// With no installer_item_location, the download fails before using the network.
        @Test func failedDownloadIsRecordedOnce() async throws {
            seedCatalog([
                pkgItem("Firefox", extra: ["installer_item_size": 100]),
                item("Top", extra: ["requires": ["Firefox"]]),
            ])
            let (result, installInfo) = await install("Firefox")
            #expect(!result)
            #expect(processedInstalls(installInfo).isEmpty)
            try expectSame(record(installInfo, "Firefox"), [
                "name": "Firefox",
                "display_name": "Firefox",
                "description": "",
                "installed": false,
                "version_to_install": "1.0",
                "installer_item_size": 100,
                "installed_size": 100,
                "note": "Download failed: No installer_item_location in pkginfo",
            ])

            // the earlier failure is remembered, and blocks items that require this one
            let (secondResult, secondInstallInfo) = await install("Top", installInfo: installInfo)
            #expect(!secondResult)
            #expect(names(secondInstallInfo) == ["Firefox", "Top"])
        }
    }
}
