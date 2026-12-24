//
//  ItemStatusTests.swift
//  MSCTests
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation
import Testing

// This target compiles ItemStatus.swift directly and has no host app, because
// launching Managed Software Center can start a real update check.

struct ExpectedText {
    let status: ItemStatus
    let raw: String
    let statusText: String
    let short: String
    let long: String
    let myItem: String

    init(_ itemStatus: ItemStatus, raw: String, status: String, short: String, long: String, myItem: String) {
        self.status = itemStatus
        self.raw = raw
        statusText = status
        self.short = short
        self.long = long
        self.myItem = myItem
    }
}

/// Every status, with the text shown before statuses were typed. A status with
/// no built-in text shows its raw value.
let expectedText = [
    ExpectedText(.notInstalled, raw: "not-installed",
                 status: "Not installed", short: "Install",
                 long: "Install", myItem: "not-installed"),
    ExpectedText(.installRequested, raw: "install-requested",
                 status: "Install requested", short: "Cancel",
                 long: "Cancel install", myItem: "Cancel install"),
    ExpectedText(.downloading, raw: "downloading",
                 status: "Downloading", short: "Cancel",
                 long: "Cancel install", myItem: "Cancel install"),
    ExpectedText(.willBeInstalled, raw: "will-be-installed",
                 status: "Will be installed", short: "Cancel",
                 long: "Cancel install", myItem: "Cancel install"),
    ExpectedText(.mustBeInstalled, raw: "must-be-installed",
                 status: "Will be installed", short: "Required",
                 long: "Install Required", myItem: "Required"),
    ExpectedText(.stagedOSInstaller, raw: "staged-os-installer",
                 status: "Will be installed", short: "Cancel",
                 long: "Cancel install", myItem: "Cancel install"),
    ExpectedText(.installing, raw: "installing",
                 status: "Installing", short: "Installing",
                 long: "Installing", myItem: "Installing"),
    ExpectedText(.installError, raw: "install-error",
                 status: "Installation Error", short: "Cancel",
                 long: "Cancel install", myItem: "Cancel install"),
    ExpectedText(.unavailable, raw: "unavailable",
                 status: "Unavailable", short: "Unavailable",
                 long: "Currently Unavailable", myItem: "unavailable"),
    ExpectedText(.installed, raw: "installed",
                 status: "Installed", short: "Remove",
                 long: "Remove", myItem: "Remove"),
    ExpectedText(.installedNotRemovable, raw: "installed-not-removable",
                 status: "Installed", short: "Installed",
                 long: "Installed", myItem: "Installed"),
    ExpectedText(.removalRequested, raw: "removal-requested",
                 status: "Removal requested", short: "Cancel",
                 long: "Cancel removal", myItem: "Cancel removal"),
    ExpectedText(.preparingRemoval, raw: "preparing-removal",
                 status: "Preparing removal", short: "Cancel",
                 long: "Cancel removal", myItem: "Cancel removal"),
    ExpectedText(.willBeRemoved, raw: "will-be-removed",
                 status: "Will be removed", short: "Cancel",
                 long: "Cancel removal", myItem: "Cancel removal"),
    ExpectedText(.removing, raw: "removing",
                 status: "Removing", short: "Removing",
                 long: "Removing", myItem: "Removing"),
    ExpectedText(.removalError, raw: "removal-error",
                 status: "Removal Error", short: "Cancel",
                 long: "Cancel removal", myItem: "Cancel removal"),
    ExpectedText(.updateAvailable, raw: "update-available",
                 status: "Update available", short: "Update",
                 long: "Update", myItem: "Update"),
    ExpectedText(.updateWillBeInstalled, raw: "update-will-be-installed",
                 status: "Update will be installed", short: "Cancel",
                 long: "Cancel update", myItem: "Remove"),
    ExpectedText(.updateMustBeInstalled, raw: "update-must-be-installed",
                 status: "Update will be installed", short: "Required",
                 long: "Update Required", myItem: "Update Required"),
    ExpectedText(.problemItem, raw: "problem-item",
                 status: "problem-item", short: "problem-item",
                 long: "problem-item", myItem: "problem-item"),
]

struct itemStatusTextTests {
    @Test func everyStatusIsCovered() {
        #expect(expectedText.map(\.status) == ItemStatus.allCases)
    }

    /// Templates and CSS, including admins' own, depend on these exact strings
    @Test func rawValuesAreUnchanged() {
        for expected in expectedText {
            #expect(expected.status.rawValue == expected.raw)
            #expect(ItemStatus(rawValue: expected.raw) == expected.status)
        }
    }

    @Test func textIsUnchanged() {
        for expected in expectedText {
            #expect(expected.status.statusText == expected.statusText, "\(expected.raw)")
            #expect(expected.status.shortActionText == expected.short, "\(expected.raw)")
            #expect(expected.status.longActionText == expected.long, "\(expected.raw)")
            #expect(expected.status.myItemActionText == expected.myItem, "\(expected.raw)")
        }
    }

    @Test func unknownStatusHasNoTypedValue() {
        #expect(ItemStatus(rawValue: "") == nil)
        #expect(ItemStatus(rawValue: "some-future-status") == nil)
        #expect(ItemStatus(rawValue: "Installed") == nil)
    }

    @Test func customLabelKeys() {
        let actionKeys: [ItemStatus: String] = [
            .notInstalled: "install",
            .installing: "installing",
            .installed: "remove",
            .installedNotRemovable: "installed",
            .removing: "removing",
            .updateAvailable: "update",
        ]
        let statusKeys: [ItemStatus: String] = [
            .installing: "installing",
            .installed: "installed",
            .installedNotRemovable: "installed",
            .removing: "removing",
        ]
        for status in ItemStatus.allCases {
            #expect(status.customActionLabelKey == actionKeys[status], "\(status)")
            #expect(status.customStatusLabelKey == statusKeys[status], "\(status)")
        }
    }
}

struct itemStatusUserActionTests {
    func click(
        _ status: ItemStatus,
        isManagedUpdate: Bool = false,
        needsUpdate: Bool = false,
        isUninstallOnly: Bool = false,
        wasSelfServiceInstall: Bool = false
    ) -> ItemStatus.ActionResult {
        return status.resultOfUserAction(
            isManagedUpdate: isManagedUpdate,
            needsUpdate: needsUpdate,
            isUninstallOnly: isUninstallOnly,
            wasSelfServiceInstall: wasSelfServiceInstall)
    }

    @Test func installRequestsInstall() {
        #expect(click(.notInstalled)
            == .change(to: .installRequested, selfService: .subscribe, needsUpdateCheck: true))
    }

    @Test func uninstallOnlyItemCannotBeInstalled() {
        #expect(click(.notInstalled, isUninstallOnly: true) == .notAllowed)
    }

    @Test func removeRequestsRemoval() {
        #expect(click(.installed)
            == .change(to: .removalRequested, selfService: .unsubscribe, needsUpdateCheck: true))
        #expect(click(.installed, isUninstallOnly: true)
            == .change(to: .removalRequested, selfService: .unsubscribe, needsUpdateCheck: true))
    }

    @Test func updateRequestsInstall() {
        #expect(click(.updateAvailable, needsUpdate: true)
            == .change(to: .installRequested, selfService: .subscribe, needsUpdateCheck: true))
    }

    @Test func cancellingUpdateMakesItAvailableAgain() {
        #expect(click(.updateWillBeInstalled, needsUpdate: true)
            == .change(to: .updateAvailable, selfService: .unmanage, needsUpdateCheck: true))
    }

    /// Only a request that Munki has not acted on yet can be cancelled without
    /// a new update check
    @Test func cancellingInstall() {
        let statuses: [ItemStatus] = [
            .stagedOSInstaller, .willBeInstalled, .installRequested, .downloading, .installError,
        ]
        for status in statuses {
            let needsCheck = status != .installRequested
            #expect(click(status)
                == .change(to: .notInstalled, selfService: .unmanage, needsUpdateCheck: needsCheck), "\(status)")
            #expect(click(status, needsUpdate: true)
                == .change(to: .updateAvailable, selfService: .unmanage, needsUpdateCheck: needsCheck), "\(status)")
        }
    }

    @Test func cancellingRemoval() {
        let statuses: [ItemStatus] = [
            .willBeRemoved, .removalRequested, .preparingRemoval, .removalError,
        ]
        for status in statuses {
            let needsCheck = status != .removalRequested
            #expect(click(status)
                == .change(to: .installed, selfService: .unmanage, needsUpdateCheck: needsCheck), "\(status)")
            // restore a self-service install that the removal request replaced
            #expect(click(status, wasSelfServiceInstall: true)
                == .change(to: .installed, selfService: .subscribe, needsUpdateCheck: needsCheck), "\(status)")
            #expect(click(status, needsUpdate: true)
                == .change(to: .updateWillBeInstalled, selfService: .unmanage, needsUpdateCheck: needsCheck),
                "\(status)")
            // the user can't opt out of a managed update
            #expect(click(status, isManagedUpdate: true, needsUpdate: true)
                == .change(to: .installed, selfService: .unmanage, needsUpdateCheck: needsCheck), "\(status)")
        }
    }

    @Test func otherStatusesIgnoreClicks() {
        let statuses: [ItemStatus] = [
            .installedNotRemovable, .installing, .removing, .mustBeInstalled,
            .updateMustBeInstalled, .unavailable, .problemItem,
        ]
        for status in statuses {
            #expect(click(status) == .noChange, "\(status)")
        }
    }

    @Test func scheduledStatuses() {
        #expect(ItemStatus.allCases.filter(\.isScheduled)
            == [.willBeInstalled, .stagedOSInstaller, .willBeRemoved, .updateWillBeInstalled])
    }
}
