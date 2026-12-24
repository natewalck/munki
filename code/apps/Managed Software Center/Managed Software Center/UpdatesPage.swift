//
//  UpdatesPage.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

// Gathers what the native Updates page shows from Munki's data

/// One item on the Updates page, and what the user can do with it there
struct UpdatesRow {
    let item: GenericItem
    var offersAction = false
}

/// The items in each section of the Updates page, in display order
func updatesPageRows(includingOptionalItems showsOptionalItems: Bool) -> [UpdatesSection: [UpdatesRow]] {
    let pendingItems = getEffectiveUpdateList()
    var rows: [UpdatesSection: [UpdatesRow]] = [
        .appleUpdates: getAppleUpdates().map { UpdatesRow(item: appleUpdateItem(from: $0)) },
        .updates: pendingItems.map {
            UpdatesRow(item: $0, offersAction: canCancel($0))
        },
        .problemUpdates: sortedByName(getProblemItems()).map { UpdatesRow(item: $0) },
    ]
    if showsOptionalItems {
        let pendingNames = Set(pendingItems.map { $0["name"] as? String ?? "" })
        for item in sortedByName(getOptionalInstallItems()) {
            let candidate = UpdatesCandidate(
                name: item["name"] as? String ?? "",
                status: item.status,
                hasNote: !(item["note"] as? String ?? "").isEmpty,
                isUninstallOnly: item["uninstall_only"] as? Bool ?? false
            )
            for section in candidate.sections(pendingNames: pendingNames) {
                rows[section, default: []].append(
                    UpdatesRow(item: item, offersAction: candidate.offersAction))
            }
        }
    }
    return rows.filter { !$0.value.isEmpty }
}

/// Only optional items can be taken off the list of pending updates
private func canCancel(_ item: GenericItem) -> Bool {
    return item is OptionalItem || (item["uninstall_only"] as? Bool ?? false)
}

private func appleUpdateItem(from update: PlistDict) -> UpdateItem {
    var update = update
    update["developer"] = "Apple"
    update["status"] = ItemStatus.willBeInstalled.rawValue
    update["apple_update"] = true
    update["note"] = ""
    return UpdateItem(update)
}

private func sortedByName<Item: GenericItem>(_ items: [Item]) -> [Item] {
    return items.sorted {
        $0["display_name_lower"] as? String ?? "" < $1["display_name_lower"] as? String ?? ""
    }
}

/// Values the layout can use for a row, in addition to the item's own
func updatesRowValues(for row: UpdatesRow) -> [String: String] {
    let restartAction = row.item["effective_restart_action"] as? String ?? ""
    var icon = ""
    if restartAction.hasSuffix("Restart") {
        icon = "static/RestartReq.png"
    } else if restartAction.hasSuffix("Logout") {
        icon = "static/LogOutReq.png"
    }
    return [
        "name": row.item["name"] as? String ?? "",
        "show_action": row.offersAction ? "yes" : "",
        "restart_action_icon": icon,
    ]
}

func updatesPageState(rows: [UpdatesSection: [UpdatesRow]], progress: UpdateProgress?) -> UpdatesPageState {
    if let progress {
        return UpdatesPageState(progress: progress)
    }
    let count = rows[.updates]?.count ?? 0
    let appleCount = rows[.appleUpdates]?.count ?? 0
    return UpdatesPageState(
        sections: Set(rows.keys),
        updateCountText: updateCountMessage(count, appleUpdateCount: appleCount),
        updateButtonText: getInstallAllButtonTextForCount(count),
        warningText: plainText(fromHTML: getWarningText()),
        appleUpdateCountText: appleCount == 0 ? "" : appleUpdateCountMessage(appleCount),
        appleWarningText: appleCount == 0 ? "" : plainText(fromHTML: getWarningText(forAppleUpdates: true))
    )
}

/// Titles that never change while the app runs
func updatesPageLabels() -> [String: String] {
    return [
        "show_apple_updates_label": MSCLocalizedString(
            "Show", comment: "Show Apple updates button title"),
        "problem_updates_header_message": MSCLocalizedString(
            "Problem updates", comment: "Problem Updates label"),
        "other_updates_header_message": MSCLocalizedString(
            "Other available updates", comment: "Other Available Updates label"),
        "optional_uninstalls_header_message": MSCLocalizedString(
            "Suggested removals", comment: "Optional Uninstalls label"),
        "optional_uninstalls_more_info_text": MSCLocalizedString(
            "These items are no longer recommended or supported by your organization. You should consider removing them.",
            comment: "Optional Uninstalls more info text"),
    ]
}

/// Finds the update for a detail page, such as "Firefox--version-1.2". Returns a copy
/// with the labels and values its page needs.
func updateItem(forDetailPage identifier: String) -> UpdateItem? {
    let (name, version) = updateNameAndVersion(fromIdentifier: identifier)
    guard let match = (getUpdateList() + getProblemItems()).first(where: {
        $0["name"] as? String ?? "" == name && $0["version_to_install"] as? String ?? "" == version
    }) else {
        return nil
    }
    let page = UpdateItem(match)
    page.addDetailSidebarLabels()
    if let date = page["force_install_after_date"] as? Date {
        page["dueLabel"] = (page["dueLabel"] as? String ?? "") + " "
        page["short_due_date"] = shortRelativeStringFromDate(discardTimeZoneFromDate(date))
    } else {
        page["dueLabel"] = ""
        page["short_due_date"] = ""
    }
    return page
}
