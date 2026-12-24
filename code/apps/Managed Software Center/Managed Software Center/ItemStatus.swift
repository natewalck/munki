//
//  ItemStatus.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

/// The state of an item shown in Managed Software Center.
///
/// The raw values are part of our interface with the HTML templates and CSS,
/// including any that admins supply in custom.zip. Do not change them.
enum ItemStatus: String, CaseIterable {
    case notInstalled = "not-installed"
    case installRequested = "install-requested"
    case downloading
    case willBeInstalled = "will-be-installed"
    case mustBeInstalled = "must-be-installed"
    case stagedOSInstaller = "staged-os-installer"
    case installing
    case installError = "install-error"
    case unavailable
    case installed
    case installedNotRemovable = "installed-not-removable"
    case removalRequested = "removal-requested"
    case preparingRemoval = "preparing-removal"
    case willBeRemoved = "will-be-removed"
    case removing
    case removalError = "removal-error"
    case updateAvailable = "update-available"
    case updateWillBeInstalled = "update-will-be-installed"
    case updateMustBeInstalled = "update-must-be-installed"
    case problemItem = "problem-item"
}

// MARK: Display text

extension ItemStatus {
    /// Localized text for an item's status line
    var statusText: String {
        switch self {
        case .notInstalled:
            return MSCLocalizedString("Not installed",
                                      comment: "Not Installed status text")
        case .installRequested:
            return MSCLocalizedString("Install requested",
                                      comment: "Install Requested status text")
        case .downloading:
            return MSCLocalizedString("Downloading",
                                      comment: "Downloading status text")
        case .willBeInstalled, .mustBeInstalled, .stagedOSInstaller:
            return MSCLocalizedString("Will be installed",
                                      comment: "Will Be Installed status text")
        case .installing:
            return MSCLocalizedString("Installing",
                                      comment: "Installing status text")
        case .installError:
            return MSCLocalizedString("Installation Error",
                                      comment: "Install Error status text")
        case .unavailable:
            return MSCLocalizedString("Unavailable",
                                      comment: "Unavailable status text")
        case .installed, .installedNotRemovable:
            return MSCLocalizedString("Installed",
                                      comment: "Installed status text")
        case .removalRequested:
            return MSCLocalizedString("Removal requested",
                                      comment: "Removal Requested status text")
        case .preparingRemoval:
            return MSCLocalizedString("Preparing removal",
                                      comment: "Preparing Removal status text")
        case .willBeRemoved:
            return MSCLocalizedString("Will be removed",
                                      comment: "Will Be Removed status text")
        case .removing:
            return MSCLocalizedString("Removing",
                                      comment: "Removing status text")
        case .removalError:
            return MSCLocalizedString("Removal Error",
                                      comment: "Removal Error status text")
        case .updateAvailable:
            return MSCLocalizedString("Update available",
                                      comment: "Update available text")
        case .updateWillBeInstalled, .updateMustBeInstalled:
            return MSCLocalizedString("Update will be installed",
                                      comment: "Update Will Be Installed status text")
        case .problemItem:
            // no built-in text; the raw status is shown
            return rawValue
        }
    }

    /// Localized 'short' text for an item's action button
    var shortActionText: String {
        switch self {
        case .notInstalled:
            return MSCLocalizedString("Install",
                                      comment: "Install action text")
        case .installRequested, .downloading, .willBeInstalled, .stagedOSInstaller,
             .installError, .removalRequested, .preparingRemoval, .willBeRemoved,
             .removalError, .updateWillBeInstalled:
            return MSCLocalizedString("Cancel",
                                      comment: "Cancel button title/short action text")
        case .mustBeInstalled, .updateMustBeInstalled:
            return MSCLocalizedString("Required",
                                      comment: "Install Required action text")
        case .installing:
            return MSCLocalizedString("Installing",
                                      comment: "Installing status text")
        case .unavailable:
            return MSCLocalizedString("Unavailable",
                                      comment: "Unavailable status text")
        case .installed:
            return MSCLocalizedString("Remove",
                                      comment: "Remove action text")
        case .installedNotRemovable:
            return MSCLocalizedString("Installed",
                                      comment: "Installed status text")
        case .removing:
            return MSCLocalizedString("Removing",
                                      comment: "Removing status text")
        case .updateAvailable:
            return MSCLocalizedString("Update",
                                      comment: "Update button title/action text")
        case .problemItem:
            // no built-in text; the raw status is shown
            return rawValue
        }
    }

    /// Localized 'long' text for an item's action button
    var longActionText: String {
        switch self {
        case .notInstalled:
            return MSCLocalizedString("Install",
                                      comment: "Install action text")
        case .installRequested, .downloading, .willBeInstalled, .stagedOSInstaller,
             .installError:
            return MSCLocalizedString("Cancel install",
                                      comment: "Cancel Install long action text")
        case .mustBeInstalled:
            return MSCLocalizedString("Install Required",
                                      comment: "Install Required action text")
        case .installing:
            return MSCLocalizedString("Installing",
                                      comment: "Installing status text")
        case .unavailable:
            return MSCLocalizedString("Currently Unavailable",
                                      comment: "Unavailable long action text")
        case .installed:
            return MSCLocalizedString("Remove",
                                      comment: "Remove action text")
        case .installedNotRemovable:
            return MSCLocalizedString("Installed",
                                      comment: "Installed status text")
        case .removalRequested, .preparingRemoval, .willBeRemoved, .removalError:
            return MSCLocalizedString("Cancel removal",
                                      comment: "Cancel Removal long action text")
        case .removing:
            return MSCLocalizedString("Removing",
                                      comment: "Removing status text")
        case .updateAvailable:
            return MSCLocalizedString("Update",
                                      comment: "Update button title/action text")
        case .updateWillBeInstalled:
            return MSCLocalizedString("Cancel update",
                                      comment: "Cancel Update long action text")
        case .updateMustBeInstalled:
            return MSCLocalizedString("Update Required",
                                      comment: "Update Required long action text")
        case .problemItem:
            // no built-in text; the raw status is shown
            return rawValue
        }
    }

    /// Localized text for an item's action button in the My Items view
    var myItemActionText: String {
        switch self {
        case .installRequested, .downloading, .willBeInstalled, .stagedOSInstaller,
             .installError:
            return MSCLocalizedString("Cancel install",
                                      comment: "Cancel Install long action text")
        case .mustBeInstalled:
            return MSCLocalizedString("Required",
                                      comment: "Install Required action text")
        case .installing:
            return MSCLocalizedString("Installing",
                                      comment: "Installing status text")
        case .installed, .updateWillBeInstalled:
            return MSCLocalizedString("Remove",
                                      comment: "Remove action text")
        case .installedNotRemovable:
            return MSCLocalizedString("Installed",
                                      comment: "Installed status text")
        case .removalRequested, .preparingRemoval, .willBeRemoved, .removalError:
            return MSCLocalizedString("Cancel removal",
                                      comment: "Cancel Removal long action text")
        case .removing:
            return MSCLocalizedString("Removing",
                                      comment: "Removing status text")
        case .updateAvailable:
            return MSCLocalizedString("Update",
                                      comment: "Update button title/action text")
        case .updateMustBeInstalled:
            return MSCLocalizedString("Update Required",
                                      comment: "Update Required long action text")
        case .notInstalled, .unavailable, .problemItem:
            // no built-in text; the raw status is shown
            return rawValue
        }
    }

    /// The custom_action_labels sub-key that can replace our built-in action
    /// button text. Each sub-key is named for the string it replaces, which is
    /// not always the status name.
    var customActionLabelKey: String? {
        switch self {
        case .notInstalled: return "install"
        case .installing: return "installing"
        case .installed: return "remove"
        case .installedNotRemovable: return "installed"
        case .removing: return "removing"
        case .updateAvailable: return "update"
        default: return nil
        }
    }

    /// The custom_action_labels sub-key that can replace our built-in status
    /// line text. Only the statuses whose status line shows one of our sub-key
    /// strings appear here; "Not installed" and "Update available" are different
    /// strings that no sub-key names, so they are left alone.
    var customStatusLabelKey: String? {
        switch self {
        case .installing: return "installing"
        case .installed, .installedNotRemovable: return "installed"
        case .removing: return "removing"
        default: return nil
        }
    }
}

// MARK: User actions

extension ItemStatus {
    /// How the user's SelfServeManifest should change
    enum SelfServiceChange {
        case subscribe
        case unsubscribe
        case unmanage
    }

    /// What should happen when the user clicks an item's action button
    enum ActionResult: Equatable {
        case change(to: ItemStatus, selfService: SelfServiceChange, needsUpdateCheck: Bool)
        /// the button does nothing for this status
        case noChange
        /// the user is not allowed to do this
        case notAllowed
    }

    /// True if Munki has already planned an install or removal for the item, so
    /// cancelling it calls for a new update check.
    var isScheduled: Bool {
        switch self {
        case .stagedOSInstaller, .willBeInstalled, .updateWillBeInstalled, .willBeRemoved:
            return true
        default:
            return false
        }
    }

    /// Returns what should happen when the user clicks the action button of an
    /// item with this status.
    func resultOfUserAction(
        isManagedUpdate: Bool,
        needsUpdate: Bool,
        isUninstallOnly: Bool,
        wasSelfServiceInstall: Bool
    ) -> ActionResult {
        switch self {
        case .updateAvailable:
            // mark the update for install
            return .change(to: .installRequested, selfService: .subscribe, needsUpdateCheck: true)
        case .updateWillBeInstalled:
            // cancel the update
            return .change(to: .updateAvailable, selfService: .unmanage, needsUpdateCheck: true)
        case .willBeRemoved, .removalRequested, .preparingRemoval, .removalError:
            // cancel the removal. If an update is available and isn't managed,
            // it will be installed, and the user can opt out of it
            return .change(
                to: needsUpdate && !isManagedUpdate ? .updateWillBeInstalled : .installed,
                selfService: wasSelfServiceInstall ? .subscribe : .unmanage,
                needsUpdateCheck: self != .removalRequested)
        case .stagedOSInstaller, .willBeInstalled, .installRequested, .downloading, .installError:
            // cancel the install request
            return .change(
                to: needsUpdate ? .updateAvailable : .notInstalled,
                selfService: .unmanage,
                needsUpdateCheck: self != .installRequested)
        case .notInstalled:
            // mark for install (blocked for uninstall_only items)
            if isUninstallOnly {
                return .notAllowed
            }
            return .change(to: .installRequested, selfService: .subscribe, needsUpdateCheck: true)
        case .installed:
            // mark for removal
            return .change(to: .removalRequested, selfService: .unsubscribe, needsUpdateCheck: true)
        case .installedNotRemovable, .installing, .removing, .mustBeInstalled,
             .updateMustBeInstalled, .unavailable, .problemItem:
            return .noChange
        }
    }
}
