//
//  UpdatesSections.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

// Decides what goes where on the Updates page. Nothing in this file reads
// preferences or files, or knows about the page's appearance.

/// The lists on the Updates page. The raw values are the names that layouts use.
enum UpdatesSection: String, CaseIterable {
    case appleUpdates = "apple_updates"
    case updates
    case problemUpdates = "problem_updates"
    case otherUpdates = "other_updates"
    case suggestedRemovals = "suggested_removals"
}

/// What we need to know about an optional item to place it on the Updates page
struct UpdatesCandidate {
    let name: String
    let status: ItemStatus?
    /// True if Munki left a note, such as why an update can't be installed
    let hasNote: Bool
    /// True if the organization suggests removing the item
    let isUninstallOnly: Bool

    /// An update exists for this installed item, but something prevents it
    var isBlockedUpdate: Bool {
        return status == .installed && hasNote
    }

    /// The sections that show this item, given the names of all pending updates
    func sections(pendingNames: Set<String>) -> [UpdatesSection] {
        var sections = [UpdatesSection]()
        if isBlockedUpdate || (status == .updateAvailable && !pendingNames.contains(name)) {
            sections.append(.otherUpdates)
        }
        if isUninstallOnly, status == .installed {
            sections.append(.suggestedRemovals)
        }
        return sections
    }

    /// Whether the user can add this item to the pending updates
    var offersAction: Bool {
        return !isBlockedUpdate
    }
}

/// Progress of a managedsoftwareupdate session
struct UpdateProgress: Equatable {
    var title = ""
    var message = ""
    var detail = ""
    /// 0 to 100, or negative if unknown
    var percent = -1.0
    var isStopButtonHidden = false
    var isStopButtonDisabled = false
}

/// What the Updates page shows apart from its lists
struct UpdatesPageState: Equatable {
    /// nil when Munki isn't checking for or installing updates
    var progress: UpdateProgress?
    /// Sections with at least one item
    var sections = Set<UpdatesSection>()
    var updateCountText = ""
    var updateButtonText = ""
    var warningText = ""
    var appleUpdateCountText = ""
    var appleWarningText = ""

    /// Values for the layout's placeholders and conditions. Conditions are met by
    /// any text, so they are "yes" or empty.
    func layoutValues() -> [String: String] {
        guard let progress else {
            return pendingValues()
        }
        return [
            "checking": "yes",
            "update_count": progress.title.isEmpty
                ? MSCLocalizedString("Checking for updates...",
                                     comment: "Checking For Updates message")
                : progress.title,
            "warning_text": "",
            "show_update_button": progress.isStopButtonHidden ? "" : "yes",
            "update_button_disabled": progress.isStopButtonDisabled ? "yes" : "",
            "install_btn_label": MSCLocalizedString(
                "Cancel", comment: "Cancel button title/short action text"),
            "primary_status_text": progress.message.isEmpty
                ? MSCLocalizedString("Update in progress.",
                                     comment: "Update In Progress primary text")
                : progress.message,
            "secondary_status_text": progress.detail,
            "progress": progress.percent < 0 ? "" : String(progress.percent),
        ]
    }

    private func pendingValues() -> [String: String] {
        var values = [
            "update_count": updateCountText,
            "warning_text": warningText,
            "show_update_button": "yes",
            "install_btn_label": updateButtonText,
            "apple_update_count": appleUpdateCountText,
            "apple_update_warning_text": appleWarningText,
        ]
        for section in sections {
            values["has_" + section.rawValue] = "yes"
        }
        if sections.isEmpty {
            values["primary_status_text"] = MSCLocalizedString(
                "Your software is up to date.", comment: "No Pending Updates primary text")
            values["secondary_status_text"] = MSCLocalizedString(
                "There is no new software for your computer at this time.",
                comment: "No Pending Updates secondary text")
        }
        return values
    }
}

/// Splits the identifier of an update's detail page into the item's name and version
func updateNameAndVersion(fromIdentifier identifier: String) -> (name: String, version: String) {
    let parts = identifier.components(separatedBy: "--version-")
    return (parts[0], parts.count > 1 ? parts[1] : "")
}

/// Makes names usable as identifiers. The first item with a name keeps it as is.
func uniqueIdentifiers(for names: [String]) -> [String] {
    var counts = [String: Int]()
    return names.map { name in
        let count = (counts[name] ?? 0) + 1
        counts[name] = count
        return count == 1 ? name : "\(name)#\(count)"
    }
}
