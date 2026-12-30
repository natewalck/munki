//
//  UpdatesPage.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import AppKit

// Contents of the native Updates page: pending updates, and other things the user can add
// to them. While Munki is busy, the page shows its progress instead.

final class UpdatesPage: NativePage {
    init() {
        super.init(name: "updates", layoutName: "updates", sidebarURL: .updates,
                   defaultLayout: defaultUpdatesLayout)
    }

    override func contents() -> NativePageContents? {
        let appDelegate = NSApp.delegate as? AppDelegate
        let controller = appDelegate?.mainWindowController
        let title = MSCLocalizedString("Updates", comment: "Updates label")
        if controller?._update_in_progress == true {
            let state = UpdatesPageState(progress: appDelegate?.statusController.updateProgress)
            return NativePageContents(title: title, values: labels.merging(state.layoutValues()) { $1 })
        }
        let lists = updatesLists(includingOptionalItems: controller?.weShouldBeObnoxious() != true)
        return NativePageContents(
            title: title,
            values: labels.merging(pageState(lists: lists).layoutValues()) { $1 },
            lists: Dictionary(uniqueKeysWithValues: lists.map { ($0.key.rawValue, $0.value) })
        )
    }

    override func performAction(_ action: LayoutBlock.Action, for item: LayoutItem,
                                in controller: MainWindowController)
    {
        if action == .itemAction {
            controller.updateItemButtonClicked(item.name)
        } else {
            super.performAction(action, for: item, in: controller)
        }
    }

    /// Displays the current progress without rebuilding the page
    func showProgress() {
        guard let progress = (NSApp.delegate as? AppDelegate)?.statusController.updateProgress else { return }
        setPageValues(UpdatesPageState(progress: progress).layoutValues())
    }

    private func pageState(lists: [UpdatesSection: [GenericItem]]) -> UpdatesPageState {
        let count = lists[.updates]?.count ?? 0
        let appleCount = lists[.appleUpdates]?.count ?? 0
        return UpdatesPageState(
            sections: Set(lists.keys),
            updateCountText: updateCountMessage(count, appleUpdateCount: appleCount),
            updateButtonText: getInstallAllButtonTextForCount(count),
            warningText: plainText(fromHTML: getWarningText()),
            appleUpdateCountText: appleCount == 0 ? "" : appleUpdateCountMessage(appleCount),
            appleWarningText: appleCount == 0 ? "" : plainText(fromHTML: getWarningText(forAppleUpdates: true))
        )
    }

    private var labels: [String: String] {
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
}

/// The items in each section of the page, in display order. Sections without items are left out.
private func updatesLists(includingOptionalItems showsOptionalItems: Bool) -> [UpdatesSection: [GenericItem]] {
    let pendingItems = getEffectiveUpdateList()
    for item in pendingItems {
        // only optional items can be taken off the list
        prepare(item, offersAction: item is OptionalItem || item["uninstall_only"] as? Bool ?? false)
    }
    let appleUpdates = getAppleUpdates().map { appleUpdateItem(from: $0) }
    let problemItems = getProblemItems()
    for item in appleUpdates + problemItems {
        prepare(item, offersAction: false)
    }
    var lists: [UpdatesSection: [GenericItem]] = [
        .appleUpdates: appleUpdates,
        .updates: pendingItems,
        .problemUpdates: sortedByDisplayName(problemItems),
    ]
    if showsOptionalItems {
        let pendingNames = Set(pendingItems.map { $0["name"] as? String ?? "" })
        for item in sortedByDisplayName(getOptionalInstallItems()) {
            let candidate = UpdatesCandidate(
                name: item["name"] as? String ?? "",
                status: item.status,
                hasNote: !(item["note"] as? String ?? "").isEmpty,
                isUninstallOnly: item["uninstall_only"] as? Bool ?? false
            )
            let sections = candidate.sections(pendingNames: pendingNames)
            if !sections.isEmpty {
                prepare(item, offersAction: candidate.offersAction)
            }
            for section in sections {
                lists[section, default: []].append(item)
            }
        }
    }
    return lists.filter { !$0.value.isEmpty }
}

/// Adds the values that only this page needs
private func prepare(_ item: GenericItem, offersAction: Bool) {
    let restartAction = item["effective_restart_action"] as? String ?? ""
    item["hide_cancel_button"] = offersAction ? "" : "hidden"
    item["requires_restart"] = restartAction.hasSuffix("Restart") ? "1" : ""
    item["requires_logout"] = restartAction.hasSuffix("Logout") ? "1" : ""
}

private func appleUpdateItem(from update: PlistDict) -> UpdateItem {
    var update = update
    update["developer"] = "Apple"
    update["status"] = ItemStatus.willBeInstalled.rawValue
    update["apple_update"] = true
    update["note"] = ""
    return UpdateItem(update)
}
