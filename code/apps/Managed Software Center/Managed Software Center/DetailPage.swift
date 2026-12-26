//
//  DetailPage.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

// Contents of the native page with details about one item, which can be an optional item
// or an update

private let blueColor = "#077BFF"

private let defaultDetailLayout: [String: Any] = [
    "blocks": [
        detailHeader,
        ["type": "divider"],
        ["type": "text", "text": "${informationLabel}", "font_size": 20, "font_weight": "semibold",
         "padding_top": 14, "padding_bottom": 5],
        ["type": "grid", "padding_bottom": 35, "blocks": informationBlocks],
        relatedItems(list: "more_in_category", title: "${moreInCategoryLabel}",
                     link: "${category_link}", showIf: "moreInCategoryLabel"),
        relatedItems(list: "more_by_developer", title: "${moreByDeveloperLabel}",
                     link: "${developer_link}", showIf: "moreByDeveloperLabel"),
    ] as [[String: Any]],
]

private let detailHeader: [String: Any] = [
    "type": "row", "spacing": 20, "padding_bottom": 24, "blocks": [
        ["type": "column", "width": 175, "alignment": "center", "padding_bottom": 20, "blocks": [
            ["type": "image", "source": "${icon}", "width": 140, "height": 140],
        ] as [[String: Any]]],
        ["type": "column", "blocks": detailDescription],
        ["type": "column", "fill_width": false, "alignment": "trailing", "padding_top": 24,
         "blocks": detailButtons],
    ] as [[String: Any]],
]

private let detailDescription: [[String: Any]] = [
    ["type": "text", "text": "${display_name}", "font_size": 24, "font_weight": "bold",
     "selectable": true, "padding_bottom": 2],
    ["type": "link", "text": "${developer}", "url": "${developer_link}",
     "show_if": "developer", "font_size": 14, "color": blueColor, "padding_bottom": 4],
    ["type": "formatted_text", "text": "${description}", "font_size": 14, "selectable": true],
]

private let detailButtons: [[String: Any]] = [
    ["type": "row", "spacing": 5, "blocks": [
        largeButton(action: "download_anyway", text: "${low_data_action_text}",
                    hideIf: "hide_low_data_button"),
        largeButton(action: "item_action", text: "${long_action_text}",
                    hideIf: "hide_cancel_button"),
    ]],
    ["type": "column", "fill_width": false, "padding_top": 18, "blocks": [restartNote]],
]

private let informationBlocks: [[String: Any]] = [
    information("${developerLabel}", [
        ["type": "link", "text": "${developer}", "url": "${developer_link}",
         "show_if": "developer", "font_size": 14, "line_limit": 1],
    ]),
    information("${sizeLabel}", [informationText("${size}")]),
    information("${categoryLabel}", [
        ["type": "link", "text": "${category}", "url": "${category_link}",
         "font_size": 14, "line_limit": 1],
    ]),
    information("${versionLabel}", [informationText("${display_version}")]),
    information("${statusLabel}", [
        ["type": "row", "spacing": 4, "blocks": informationStatus],
    ]),
    ["type": "column", "padding_top": 15, "padding_bottom": 10, "blocks": [
        ["type": "text", "text": "${dueLabel}", "show_if": "dueLabel",
         "font_size": 14, "color": "warning"],
        ["type": "text", "text": "${short_due_date}", "show_if": "short_due_date",
         "font_size": 14, "color": "warning"],
        restartNote,
    ] as [[String: Any]]],
]

private let informationStatus: [[String: Any]] = [
    ["type": "spinner", "show_for_status": busyStatuses],
    ["type": "text", "text": "${status_text}", "font_size": 14, "selectable": true,
     "color": "warning", "show_for_status": highlightedStatuses],
    ["type": "text", "text": "${status_text}", "font_size": 14, "selectable": true,
     "hide_for_status": highlightedStatuses],
    ["type": "link", "url": "munki://updates", "label": "${UpdatesLabel}",
     "show_for_status": pendingStatuses, "blocks": [
         ["type": "image", "source": "static/FollowLink.png", "width": 12, "height": 12,
          "padding_top": 3],
     ] as [[String: Any]]],
]

private let restartNote: [String: Any] = [
    "type": "row", "spacing": 4, "show_if": "restart_action_text", "blocks": [
        ["type": "text", "text": "${restart_action_text}", "font_size": 14, "color": "warning"],
        ["type": "image", "source": "static/RestartReq.png", "width": 11, "height": 11,
         "show_if": "requires_restart", "padding_top": 3],
        ["type": "image", "source": "static/LogOutReq.png", "width": 11, "height": 11,
         "show_if": "requires_logout", "padding_top": 3],
    ] as [[String: Any]],
]

private func largeButton(action: String, text: String, hideIf: String) -> [String: Any] {
    return ["type": "button", "action": action, "text": text, "hide_if": hideIf,
            "uppercase": true, "font_size": 11, "height": 30, "min_width": 90,
            "color": "#FFFFFF", "background_color": blueColor]
}

private func information(_ label: String, _ blocks: [[String: Any]]) -> [String: Any] {
    let label: [String: Any] = ["type": "text", "text": label, "font_size": 14, "color": "secondary"]
    return ["type": "column", "padding_top": 15, "padding_bottom": 10, "blocks": [label] + blocks]
}

private func informationText(_ text: String) -> [String: Any] {
    return ["type": "text", "text": text, "font_size": 14, "selectable": true]
}

private func relatedItems(list: String, title: String, link: String, showIf: String) -> [String: Any] {
    return ["type": "column", "full_width": true, "background_color": layoutBandColor,
            "show_if": showIf, "blocks": [
                ["type": "divider"],
                ["type": "row", "padding_top": 14, "blocks": [
                    ["type": "text", "text": title, "font_size": 20, "font_weight": "semibold",
                     "line_limit": 1],
                    ["type": "spacer"],
                    ["type": "link", "text": "${seeAllLocalizedString}", "url": link,
                     "font_size": 16, "color": blueColor],
                ] as [[String: Any]]],
                ["type": "list", "items": list, "max_rows": 1, "padding_top": 10, "padding_bottom": 4,
                 "blocks": [defaultSoftwareRow(button: ["background_color": "#FFFFFF"])]],
            ] as [[String: Any]]]
}

final class DetailPage: NativePage {
    private let findItem: () -> GenericItem?
    private var shuffle = StableShuffle()
    /// Most items that we show from the same category or developer
    private static let maxRelatedItems = 4

    init(optionalItemNamed itemName: String, pageName: String) {
        findItem = {
            getOptionalInstallItems().first { $0["name"] as? String == itemName }
        }
        super.init(name: pageName, layoutName: "detail", sidebarURL: .software,
                   defaultLayout: defaultDetailLayout)
    }

    init(updateWithIdentifier identifier: String, pageName: String) {
        findItem = { updateItem(forDetailPage: identifier) }
        super.init(name: pageName, layoutName: "detail", sidebarURL: .updates,
                   defaultLayout: defaultDetailLayout)
    }

    override var hasFooter: Bool { return false }

    override func contents() -> NativePageContents? {
        guard let item = findItem() else {
            msc_debug_log("No detail found for \(name)")
            return nil
        }
        var contents = NativePageContents()
        contents.title = item["display_name"] as? String ?? item["name"] as? String ?? ""
        contents.item = item
        contents.values = labels
        if item is OptionalItem {
            // the Updates page hides the button of some items
            contents.values["hide_cancel_button"] = ""
        }
        let restartAction = item["effective_restart_action"] as? String ?? ""
        contents.values["requires_restart"] =
            ["RequireRestart", "RecommendRestart"].contains(restartAction) ? "1" : ""
        contents.values["requires_logout"] =
            ["RequireLogout", "RecommendLogout"].contains(restartAction) ? "1" : ""

        let otherItems = getOptionalInstallItems().filter {
            $0["name"] as? String != item["name"] as? String && $0.status != .installed
        }
        let developer = item["developer"] as? String ?? ""
        if let category = item["category"] as? String {
            contents.values["category_link"] = "munki://category-\(quote(category)).html"
            let items = relatedItems(from: otherItems.filter {
                $0["category"] as? String == category && $0["developer"] as? String ?? "" != developer
            })
            contents.lists["more_in_category"] = items
            contents.values["moreInCategoryLabel"] = items.isEmpty ? "" : String(
                format: MSCLocalizedString("More in %@", comment: "Sidebar More In Category label"),
                category)
        }
        if !developer.isEmpty {
            contents.values["developer_link"] = "munki://developer-\(quote(developer)).html"
            let items = relatedItems(from: otherItems.filter { $0["developer"] as? String == developer })
            contents.lists["more_by_developer"] = items
            contents.values["moreByDeveloperLabel"] = items.isEmpty ? "" : String(
                format: MSCLocalizedString("More by %@", comment: "Sidebar More By Developer label"),
                developer)
        }
        return contents
    }

    private func relatedItems(from items: [OptionalItem]) -> [OptionalItem] {
        return sortedByDisplayName(Array(shuffle(items).prefix(DetailPage.maxRelatedItems)))
    }

    private var labels: [String: String] {
        let colon = CharacterSet(charactersIn: ":")
        return [
            "informationLabel": MSCLocalizedString("Information", comment: "Sidebar Information label"),
            "categoryLabel": MSCLocalizedString("Category:", comment: "Sidebar Category label")
                .trimmingCharacters(in: colon),
            "versionLabel": MSCLocalizedString("Version:", comment: "Sidebar Version label")
                .trimmingCharacters(in: colon),
            "sizeLabel": MSCLocalizedString("Size:", comment: "Sidebar Size label")
                .trimmingCharacters(in: colon),
            "developerLabel": MSCLocalizedString("Developer:", comment: "Sidebar Developer label")
                .trimmingCharacters(in: colon),
            "statusLabel": MSCLocalizedString("Status:", comment: "Sidebar Status label")
                .trimmingCharacters(in: colon),
            "typeLabel": MSCLocalizedString("Type", comment: "Sidebar Type label"),
            "seeAllLocalizedString": MSCLocalizedString("See All", comment: "See All link text"),
        ]
    }
}

/// Finds the update for an address such as munki://updatedetail-Firefox--version-130.0
func updateItem(forDetailPage identifier: String) -> UpdateItem? {
    let components = identifier.components(separatedBy: "--version-")
    let name = components[0]
    let version = components.count > 1 ? components[1] : ""
    let foundItem = (getUpdateList() + getProblemItems()).first {
        $0["name"] as? String ?? "" == name && $0["version_to_install"] as? String ?? "" == version
    }
    guard let foundItem else { return nil }
    let item = UpdateItem(foundItem)
    if let deadline = item["force_install_after_date"] as? Date {
        item["dueLabel"] = MSCLocalizedString("Due:", comment: "Sidebar Due label")
            .trimmingCharacters(in: CharacterSet(charactersIn: ":"))
        item["short_due_date"] = shortRelativeStringFromDate(discardTimeZoneFromDate(deadline))
    }
    return item
}
