//
//  installerTests.swift
//  munkiCLItesting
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

private func item(_ name: String, _ extra: PlistDict = [:]) -> InstallInfoItem {
    let base: PlistDict = ["name": name, "version_to_install": "1.0", "installer_item": "\(name).pkg"]
    return InstallInfoItem(base.merging(extra) { $1 })
}

private func names(_ items: [InstallInfoItem]) -> [String] {
    return items.compactMap { $0.name }
}

private func names(ofResults results: [PlistDict]) -> [String] {
    return results.compactMap { $0["name"] as? String }
}

struct installModeTests {
    @Test func matchesTheOptions() {
        #expect(InstallMode(onlyUnattended: false, considerBlockingApps: false) == .everything)
        #expect(InstallMode(onlyUnattended: false, considerBlockingApps: true) == .nondisruptive)
        // blocking apps are always considered for unattended sessions
        #expect(InstallMode(onlyUnattended: true, considerBlockingApps: false) == .unattended)
        #expect(InstallMode(onlyUnattended: true, considerBlockingApps: true) == .unattended)
    }
}

struct requiresRestartTests {
    @Test(arguments: [("RequireRestart", true), ("RecommendRestart", true), ("RequireLogout", false), ("None", false)])
    func followsRestartAction(action: String, expected: Bool) {
        #expect(requiresRestartForInstall(["RestartAction": action]) == expected)
        #expect(requiresRestartForUninstall(["RestartAction": action]) == expected)
    }

    @Test func noRestartActionMeansNoRestart() {
        #expect(!requiresRestartForInstall([:]))
        #expect(!requiresRestartForUninstall([:]))
    }

    @Test func uninstallCanHaveItsOwnAction() {
        let pkginfo: InstallInfoItem = ["RestartAction": "RequireRestart", "RestartActionForUninstall": "None"]
        #expect(requiresRestartForInstall(pkginfo))
        #expect(!requiresRestartForUninstall(pkginfo))
    }
}

struct itemPrereqsInSkippedItemsTests {
    @Test func findsRequiredAndUpdatedItems() {
        let current = item("Current", ["requires": ["Lib", "Other"], "update_for": ["Main"]])
        #expect(itemPrereqsInSkippedItems(currentItem: current, skippedItems: [item("Main"), item("Lib")]) == ["Lib", "Main"])
    }

    @Test func versionMustMatchIfThereIsOne() {
        let skipped = [item("Lib", ["version_to_install": "2.0.0"])]
        #expect(itemPrereqsInSkippedItems(currentItem: item("A", ["requires": ["Lib-2.0"]]), skippedItems: skipped) == ["Lib-2.0"])
        #expect(itemPrereqsInSkippedItems(currentItem: item("A", ["requires": ["Lib-1.0"]]), skippedItems: skipped).isEmpty)
    }

    @Test func nothingSkippedMeansNoMatches() {
        #expect(itemPrereqsInSkippedItems(currentItem: item("A", ["requires": ["Lib"]]), skippedItems: []).isEmpty)
    }
}

struct reasonToSkipInstallTests {
    private func reason(
        _ item: InstallInfoItem, _ mode: InstallMode, skipped: [InstallInfoItem] = [], blocked: Bool = false
    ) -> SkipReason? {
        return reasonToSkipInstall(of: item, mode: mode, skippedInstalls: skipped) { _ in blocked }
    }

    @Test func ordinaryItemIsInstalled() {
        #expect(reason(item("A"), .everything) == nil)
        #expect(reason(item("A"), .nondisruptive) == nil)
        #expect(reason(item("A", ["unattended_install": true]), .unattended) == nil)
    }

    @Test func attendedItemIsSkippedOnlyWhenUnattended() {
        #expect(reason(item("A"), .unattended) == SkipReason(
            severity: .detail,
            message: "Skipping install of A because it's not unattended, and we can only do unattended installs at this time."
        ))
    }

    @Test func blockingAppsAreIgnoredOnlyWhenInstallingEverything() {
        let unattended = item("A", ["unattended_install": true])
        let expected = SkipReason(
            severity: .info, message: "Skipping install of A because blocking applications are running."
        )
        #expect(reason(unattended, .everything, blocked: true) == nil)
        #expect(reason(unattended, .nondisruptive, blocked: true) == expected)
        #expect(reason(unattended, .unattended, blocked: true) == expected)
    }

    @Test func restartActionIsIgnoredOnlyWhenInstallingEverything() {
        let needsLogout = item("A", ["unattended_install": true, "RestartAction": "RequireLogout"])
        let expected = SkipReason(
            severity: .warning, message: "Skipping install of A because RestartAction is RequireLogout."
        )
        #expect(reason(needsLogout, .everything) == nil)
        #expect(reason(needsLogout, .nondisruptive) == expected)
        #expect(reason(needsLogout, .unattended) == expected)
        #expect(reason(item("A", ["RestartAction": "None"]), .nondisruptive) == nil)
    }

    @Test func itemNeedingASkippedItemIsSkippedInEveryMode() {
        let dependent = item("A", ["unattended_install": true, "requires": ["Lib"]])
        #expect(reason(dependent, .everything, skipped: [item("Lib")]) == SkipReason(
            severity: .detail, message: "Skipping install of A because these prerequisites were not installed: Lib"
        ))
        #expect(reason(dependent, .unattended, skipped: [item("Lib")]) == SkipReason(
            severity: .detail, message: "Skipping install of A because these prerequisites were skipped: Lib"
        ))
    }

    @Test func startosinstallIsNotSupported() {
        #expect(reason(item("A", ["installer_type": "startosinstall"]), .everything)?.severity == .debug)
    }
}

struct shouldKeepInstallerTests {
    private let sharedDmg = item("A", ["installer_item": "Suite.dmg"])

    @Test func unneededInstallerIsNotKept() {
        #expect(!shouldKeepInstaller(for: sharedDmg, laterItems: [item("B")], skippedInstalls: [item("C")]))
    }

    @Test func installerForALaterOrSkippedItemIsKept() {
        let other = item("B", ["installer_item": "Suite.dmg"])
        #expect(shouldKeepInstaller(for: sharedDmg, laterItems: [item("C"), other], skippedInstalls: []))
        #expect(shouldKeepInstaller(for: sharedDmg, laterItems: [], skippedInstalls: [other]))
    }

    @Test func onlyPrecachedOnDemandItemsAreKept() {
        #expect(shouldKeepInstaller(for: item("A", ["precache": true, "OnDemand": true]), laterItems: [], skippedInstalls: []))
        #expect(!shouldKeepInstaller(for: item("A", ["precache": true]), laterItems: [], skippedInstalls: []))
        #expect(!shouldKeepInstaller(for: item("A", ["OnDemand": true]), laterItems: [], skippedInstalls: []))
    }
}

struct installItemTests {
    @Test func missingInstallerFails() async {
        #expect(await installItem(["name": "A"]) == .failed)
        #expect(await installItem(item("A", ["installer_item": "\(UUID().uuidString).pkg"])) == .failed)
    }

    @Test func nopkgItemRunsItsScripts() async {
        let nopkg = item("A", ["installer_type": "nopkg", "RestartAction": "RequireRestart"])
        #expect(await installItem(nopkg) == InstallOutcome(exitcode: 0, restartNeeded: true))
        // a failed preinstall_script stops the install, and there's nothing to restart for
        var failing = nopkg
        failing["preinstall_script"] = "#!/bin/sh\nexit 3\n"
        #expect(await installItem(failing) == InstallOutcome(exitcode: 3))
        // but the item is already installed when a postinstall_script fails
        var failingLater = nopkg
        failingLater["postinstall_script"] = "#!/bin/sh\nexit 3\n"
        #expect(await installItem(failingLater).exitcode == 0)
    }
}

/// These stand in for actual installs and removals, and for the run report (which isn't thread-safe)
struct processInstallsTests {
    @Test func installsInOrderAndRecordsResults() async {
        var installed = [String]()
        var results = [PlistDict]()
        let outcome = await processInstalls(
            [item("A"), item("B", ["display_name": "Bee"])],
            mode: .everything,
            install: { installed += names([$0]); return InstallOutcome(exitcode: 0) },
            recordResult: { results.append($0) }
        )
        #expect(installed == ["A", "B"])
        #expect(!outcome.restartNeeded)
        #expect(outcome.skipped.isEmpty)
        #expect(results.map { $0["display_name"] as? String } == ["A", "Bee"])
        #expect(results.allSatisfy { $0["status"] as? Int == 0 && $0["version"] as? String == "1.0" })
        #expect(results.allSatisfy { $0["applesus"] as? Bool == false && $0["unattended"] as? Bool == false })
    }

    @Test func failureIsSkippedAlongWithWhatNeedsIt() async {
        var attempted = [String]()
        var results = [PlistDict]()
        let outcome = await processInstalls(
            [item("Lib"), item("NeedsLib", ["requires": ["Lib"]]), item("Other")],
            mode: .everything,
            install: {
                attempted += names([$0])
                return InstallOutcome(exitcode: names([$0]) == ["Lib"] ? 1 : 0)
            },
            recordResult: { results.append($0) }
        )
        #expect(attempted == ["Lib", "Other"])
        #expect(names(outcome.skipped) == ["Lib", "NeedsLib"])
        // an item we never tried to install has no result
        #expect(names(ofResults: results) == ["Lib", "Other"])
        #expect(results.map { $0["status"] as? Int } == [1, 0])
    }

    @Test func anyItemCanNeedARestart() async {
        let outcome = await processInstalls(
            [item("A"), item("B")],
            mode: .everything,
            install: { InstallOutcome(exitcode: 0, restartNeeded: names([$0]) == ["A"]) },
            recordResult: { _ in }
        )
        #expect(outcome.restartNeeded)
    }
}

struct skippedItemsThatRequireTests {
    @Test func findsItemsByNameWhateverTheVersion() {
        let skipped = [
            item("App", ["requires": ["Lib-1.0"]]),
            item("Plugin", ["update_for": ["Lib"]]),
            item("Other", ["requires": ["Library"]]),
        ]
        #expect(skippedItemsThatRequire(item("Lib"), skippedItems: skipped) == ["App", "Plugin"])
    }
}

struct reasonToSkipRemovalTests {
    private func reason(
        _ item: InstallInfoItem, _ mode: InstallMode, skipped: [InstallInfoItem] = [], blocked: Bool = false
    ) -> SkipReason? {
        return reasonToSkipRemoval(of: item, mode: mode, skippedRemovals: skipped) { _ in blocked }
    }

    @Test func unattendedInstallDoesNotMeanUnattendedUninstall() {
        #expect(reason(item("A", ["unattended_install": true]), .unattended) == SkipReason(
            severity: .detail, message: "Skipping removal of A because it's not unattended."
        ))
        #expect(reason(item("A", ["unattended_uninstall": true]), .unattended) == nil)
    }

    @Test func blockingAppsAreIgnoredOnlyWhenRemovingEverything() {
        #expect(reason(item("A"), .everything, blocked: true) == nil)
        #expect(reason(item("A"), .nondisruptive, blocked: true) == SkipReason(
            severity: .info, message: "Skipping removal of A because blocking applications are running."
        ))
    }

    @Test func uninstallRestartActionIsUsedIfThereIsOne() {
        let both: PlistDict = ["RestartAction": "RequireRestart", "RestartActionForUninstall": "RequireLogout"]
        #expect(reason(item("A", both), .nondisruptive) == SkipReason(
            severity: .warning, message: "Skipping removal of A because RestartActionForUninstall is RequireLogout."
        ))
        #expect(reason(item("A", ["RestartAction": "RequireRestart"]), .nondisruptive) == SkipReason(
            severity: .warning, message: "Skipping removal of A because RestartAction is RequireRestart."
        ))
        let uninstallNeedsNothing: PlistDict = ["RestartAction": "RequireRestart", "RestartActionForUninstall": "None"]
        #expect(reason(item("A", uninstallNeedsNothing), .nondisruptive) == nil)
    }

    @Test func itemNeededByASkippedItemIsSkipped() {
        #expect(reason(item("Lib"), .everything, skipped: [item("App", ["requires": ["Lib"]])]) == SkipReason(
            severity: .detail, message: "Skipping removal of Lib because these skipped items require it: App"
        ))
    }
}

struct processRemovalsTests {
    /// Every removal here fails, because a successful one also edits the self-serve manifest
    @Test func failureIsSkippedAlongWithWhatItNeeds() async {
        var attempted = [String]()
        var results = [PlistDict]()
        let outcome = await processRemovals(
            [
                item("App", ["installed": true, "requires": ["Lib"]]),
                item("Lib", ["installed": true]),
                item("NotInstalled", ["installed": false]),
                item("Other", ["installed": true]),
            ],
            mode: .everything,
            uninstall: { attempted += names([$0]); return InstallOutcome(exitcode: 5) },
            recordResult: { results.append($0) }
        )
        #expect(attempted == ["App", "Other"])
        // an item that isn't installed doesn't need to be tried again
        #expect(names(outcome.skipped) == ["App", "Lib", "Other"])
        #expect(names(ofResults: results) == ["App", "Other"])
        #expect(results.allSatisfy { $0["status"] as? Int == 5 })
    }
}

struct uninstallItemTests {
    @Test(arguments: [
        [:],
        ["uninstall_method": "remove_app"],
        ["uninstall_method": "no_such_method"],
        ["uninstall_method": "removepackages"],
        ["uninstall_method": "removepackages", "packages": [String]()],
        ["uninstall_method": "uninstall_package"],
        ["uninstall_method": "remove_copied_items"],
    ] as [[String: any Sendable]])
    func unusablePkginfoFails(pkginfo: [String: any Sendable]) async {
        // even if a restart was asked for, nothing was removed
        let outcome = await uninstallItem(item("A", (pkginfo as PlistDict).merging(["RestartAction": "RequireRestart"]) { $1 }))
        #expect(outcome == .failed)
    }

    @Test func uninstallScriptExitCodeIsUsed() async {
        let pkginfo = item("A", [
            "uninstall_method": "uninstall_script",
            "uninstall_script": "#!/bin/sh\nexit 4\n",
            "RestartAction": "RequireRestart",
        ])
        #expect(await uninstallItem(pkginfo) == InstallOutcome(exitcode: 4, restartNeeded: true))
    }

    @Test func failedPreuninstallScriptStopsTheRemoval() async throws {
        let testDir = try #require(TempDir.shared.makeTempDir())
        defer { try? FileManager.default.removeItem(atPath: testDir) }
        let pkginfo = item("A", [
            "preuninstall_script": "#!/bin/sh\nexit 2\n",
            "uninstall_method": "remove_copied_items",
            "items_to_remove": [["destination_path": testDir, "source_item": "file"]],
        ])
        let file = (testDir as NSString).appendingPathComponent("file")
        try #require(FileManager.default.createFile(atPath: file, contents: nil))
        #expect(await uninstallItem(pkginfo) == InstallOutcome(exitcode: 2))
        #expect(pathExists(file))
        // without that script the file is removed
        var removable = pkginfo
        removable["preuninstall_script"] = nil
        #expect(await uninstallItem(removable) == InstallOutcome(exitcode: 0))
        #expect(!pathExists(file))
    }
}

struct removeCopiedItemsTests {
    @Test func destinationItemWins() throws {
        let testDir = try #require(TempDir.shared.makeTempDir())
        defer { try? FileManager.default.removeItem(atPath: testDir) }
        let renamed = (testDir as NSString).appendingPathComponent("Renamed.app")
        let original = (testDir as NSString).appendingPathComponent("Original.app")
        for path in [renamed, original] {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
        #expect(removeCopiedItems([["source_item": "Original.app", "destination_item": renamed, "destination_path": "/nope"]]))
        #expect(!pathExists(renamed))
        #expect(pathExists(original))
    }

    @Test func missingItemIsNotAnError() {
        #expect(removeCopiedItems([["source_item": "\(UUID().uuidString).app", "destination_path": "/private/tmp"]]))
    }

    @Test func incompleteInfoIsAnError() {
        #expect(!removeCopiedItems([]))
        #expect(!removeCopiedItems([["destination_path": "/private/tmp"]]))
        #expect(!removeCopiedItems([["source_item": "Foo.app"]]))
    }
}

struct updateOptionalItemsTests {
    private func updated(_ item: InstallInfoItem, removals: [PlistDict] = [], installs: [PlistDict] = []) -> InstallInfoItem {
        return updateOptionalItems(
            updateOptionalItems([item], withRemovalResults: removals), withInstallResults: installs
        )[0]
    }

    @Test func successfulRemoval() {
        let result = updated(item("A", ["installed": true, "will_be_removed": true]), removals: [["name": "A", "status": 0]])
        #expect(result["installed"] as? Bool == false)
        #expect(result["will_be_removed"] as? Bool == false)
        #expect(result["removal_error"] == nil)
    }

    @Test func failedRemoval() {
        let result = updated(item("A", ["installed": true, "will_be_removed": true]), removals: [["name": "A", "status": 1]])
        #expect(result["installed"] as? Bool == true)
        #expect(result["will_be_removed"] as? Bool == false)
        #expect(result["removal_error"] as? Bool == true)
    }

    @Test(arguments: [false, true])
    func successfulInstall(onDemand: Bool) {
        let result = updated(
            item("A", ["installed": false, "needs_update": true, "will_be_installed": true, "OnDemand": onDemand]),
            installs: [["name": "A", "version": "1.0", "status": 0]]
        )
        #expect(result["installed"] as? Bool == !onDemand)
        #expect(result["needs_update"] as? Bool == false)
        #expect(result["will_be_installed"] as? Bool == false)
        #expect(result["install_error"] == nil)
    }

    @Test func failedInstall() {
        let result = updated(
            item("A", ["installed": false, "will_be_installed": true]),
            installs: [["name": "A", "version": "1.0", "status": 1]]
        )
        #expect(result["installed"] as? Bool == false)
        #expect(result["will_be_installed"] as? Bool == false)
        #expect(result["install_error"] as? Bool == true)
    }

    @Test func resultsForOtherItemsAndVersionsChangeNothing() {
        let result = updated(
            item("A", ["installed": false, "will_be_installed": true]),
            removals: [["name": "B", "status": 0]],
            installs: [["name": "A", "version": "2.0", "status": 0], ["name": "B", "version": "1.0", "status": 0]]
        )
        #expect(result["installed"] as? Bool == false)
        #expect(result["will_be_installed"] as? Bool == true)
        #expect(result["will_be_removed"] == nil)
    }
}

struct validateSourceAndDestinationTests {
    /// Returns a directory that has an item named Foo.app
    private func mountpoint() throws -> String {
        let testDir = try #require(TempDir.shared.makeTempDir())
        let app = (testDir as NSString).appendingPathComponent("Foo.app")
        try FileManager.default.createDirectory(atPath: app, withIntermediateDirectories: true)
        return testDir
    }

    @Test func findsTheDestination() throws {
        let mountpoint = try mountpoint()
        defer { try? FileManager.default.removeItem(atPath: mountpoint) }
        func destination(_ item: ItemToCopy) -> String? {
            var item = item
            item["source_item"] = "Foo.app"
            return validateSourceAndDestination(mountpoint: mountpoint, item: item)?.destination
        }
        #expect(destination(["destination_path": "/private/tmp"]) == "/private/tmp/Foo.app")
        #expect(destination(["destination_path": "/private/tmp", "destination_item": "Bar.app"]) == "/private/tmp/Bar.app")
        #expect(destination(["destination_item": "/private/tmp/Bar.app"]) == "/private/tmp/Bar.app")
        #expect(destination([:]) == nil)
    }

    @Test func sourceMustExist() throws {
        let mountpoint = try mountpoint()
        defer { try? FileManager.default.removeItem(atPath: mountpoint) }
        #expect(validateSourceAndDestination(mountpoint: mountpoint, item: ["destination_path": "/private/tmp"]) == nil)
        #expect(validateSourceAndDestination(
            mountpoint: mountpoint, item: ["source_item": "Nope.app", "destination_path": "/private/tmp"]
        ) == nil)
    }
}

struct forceInstallPackageCheckTests {
    /// Runs the check on the given items and returns its result and the names
    /// of the items that are unattended afterwards
    private func check(_ items: [InstallInfoItem]) throws -> (status: ForceInstallStatus, unattended: [String]) {
        let dir = NSTemporaryDirectory() + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = dir + "/InstallInfo.plist"
        var installInfo = InstallInfo()
        installInfo.managedInstalls = items
        try writePlist(installInfo.plist, toFile: path)
        let status = forceInstallPackageCheck(infoDir: dir)
        let updated = try InstallInfo(#require(readPlist(fromFile: path) as? PlistDict))
        let checked = try #require(updated.managedInstalls)
        #expect(names(checked) == names(items))
        return (status, names(checked.filter { $0.unattendedInstall }))
    }

    private let overdue: PlistDict = ["force_install_after_date": Date(timeIntervalSinceNow: -48 * 3600)]
    private let later: PlistDict = ["force_install_after_date": Date(timeIntervalSinceNow: 48 * 3600)]

    @Test func marksEveryOverdueItem() throws {
        let result = try check([
            item("A", overdue), item("B", overdue), item("Later", later), item("NoDate"), item("C", overdue),
        ])
        #expect(result.status == .now)
        #expect(result.unattended == ["A", "B", "C"])
    }

    @Test func leavesItemsWithARestartActionAlone() throws {
        let restart = overdue.merging(["RestartAction": "RequireRestart"]) { $1 }
        let result = try check([item("A", overdue), item("Restart", restart), item("B", overdue)])
        #expect(result.status == .restart)
        #expect(result.unattended == ["A", "B"])
    }

    @Test func changesNothingBeforeTheDate() throws {
        let result = try check([item("Later", later), item("NoDate")])
        #expect(result.status == .none)
        #expect(result.unattended.isEmpty)
    }
}

struct installInfoTests {
    @Test func sectionsMustBeListsOfDictionaries() {
        let installInfo: InstallInfo = ["managed_installs": [["name": "A"]], "removals": ["B"], "optional_installs": "C"]
        #expect(installInfo.managedInstalls?.map(\.name) == ["A"])
        #expect(installInfo.removals == nil)
        #expect(installInfo.optionalInstalls == nil)
        #expect(installInfo.optionalUninstalls == nil)
    }

    @Test func unknownKeysAreKept() {
        var installInfo: InstallInfo = ["managed_installs": [["name": "A", "_custom": 1] as PlistDict], "featured_items": ["A"]]
        var items = installInfo.managedInstalls ?? []
        items[0].unattendedInstall = true
        installInfo.managedInstalls = items
        let expected: PlistDict = [
            "managed_installs": [["name": "A", "_custom": 1, "unattended_install": true] as PlistDict],
            "featured_items": ["A"],
        ]
        #expect(installInfo.plist as NSDictionary == expected as NSDictionary)
    }

    @Test func appendingReplacesAnInvalidList() {
        var installInfo: InstallInfo = ["removals": "A", "managed_installs": [["name": "A"]]]
        for section in ["removals", "managed_installs", "optional_installs"] {
            installInfo.append(item("B"), to: section)
        }
        #expect(names(installInfo.removals ?? []) == ["B"])
        #expect(names(installInfo.managedInstalls ?? []) == ["A", "B"])
        #expect(names(installInfo.optionalInstalls ?? []) == ["B"])
    }

    @Test func settingNilRemovesTheKey() {
        var a = item("A", ["note": "B"])
        a.note = nil
        a.downloadKbytesPerSec = nil
        #expect(a.plist.keys.sorted() == item("A").plist.keys.sorted())
    }

    @Test func unknownInstalledStateIsNotRecordedAsNotInstalled() {
        #expect(item("A", ["installed": false]).isRecordedAsNotInstalled)
        #expect(!item("A", ["installed": true]).isRecordedAsNotInstalled)
        #expect(!item("A").isRecordedAsNotInstalled)
        #expect(!item("A", ["installed": "false"]).isRecordedAsNotInstalled)
    }

    @Test func onlyListsArePrerequisites() {
        #expect(item("A", ["requires": ["B"], "update_for": ["C"]]).prerequisites == ["B", "C"])
        #expect(item("A", ["requires": "B", "update_for": ["C"]]).prerequisites == ["C"])
        #expect(item("A", ["requires": ["B", 1] as [Any]]).prerequisites.isEmpty)
    }

    @Test func emptyNamesAreNotShown() {
        let unnamed: InstallInfoItem = ["name": "", "display_name": ""]
        #expect(unnamed.visibleName == "<unknown>")
        #expect(unnamed.visibleDisplayName == "<unknown>")
        #expect(item("A", ["display_name": ""]).visibleDisplayName == "A")
    }

    @Test func itemToCopyHasDefaultPermissions() {
        let defaults: ItemToCopy = ["source_item": "Foo.app"]
        #expect([defaults.user, defaults.group, defaults.mode] == ["root", "admin", "o-w,go+rX"])
        // a mode has to be a string
        let odd: ItemToCopy = ["user": "501", "group": "wheel", "mode": 755]
        #expect([odd.user, odd.group, odd.mode] == ["501", "wheel", "o-w,go+rX"])
    }
}
