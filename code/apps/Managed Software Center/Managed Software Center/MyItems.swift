//
//  MyItems.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

// Contents of the native My Items page, which shows all current optional items
// the user has chosen

/// Statuses that offer a link to the Updates page
private let pendingStatuses = [
    "install-requested", "will-be-installed", "update-will-be-installed",
    "removal-requested", "will-be-removed",
]
private let busyStatuses = ["downloading", "preparing-removal", "installing", "removing"]
private let removalStatuses = ["will-be-removed", "removal-requested"]
/// Statuses shown in the warning color, as they are on the HTML pages
private let highlightedStatuses = pendingStatuses + [
    "downloading", "preparing-removal", "update-available",
    "install-error", "removal-error", "unavailable",
]

private let defaultMyItemsLayout: [String: Any] = [
    "blocks": [
        ["type": "text", "text": "${my_items_header_label}",
         "font_size": 32, "font_weight": "bold", "padding_bottom": 8],
        ["type": "divider"],
        ["type": "list", "blocks": [defaultMyItemsRow], "empty_blocks": [
            ["type": "text", "text": "${primary_results_text}", "alignment": "center",
             "font_size": 20, "font_weight": "bold", "padding_top": 100, "padding_bottom": 6],
            ["type": "link", "text": "${secondary_results_text}", "url": "munki://category-all",
             "font_size": 14, "font_weight": "bold", "color": "secondary", "padding_bottom": 100],
        ] as [[String: Any]]],
    ] as [[String: Any]],
]

private let defaultMyItemsRow: [String: Any] = [
    "type": "row", "spacing": 20, "padding_top": 15, "blocks": [
        ["type": "link", "url": "${detail_link}", "label": "${display_name}", "blocks": [
            ["type": "image", "source": "${icon}", "width": 90, "height": 90],
        ] as [[String: Any]]],
        ["type": "column", "blocks": [
            ["type": "column", "height": 108, "spacing": 1, "blocks": defaultMyItemsDetails],
            ["type": "divider"],
        ] as [[String: Any]]],
    ] as [[String: Any]],
]

private let defaultMyItemsDetails: [[String: Any]] = [
    ["type": "link", "text": "${display_name}", "url": "${detail_link}",
     "font_size": 15, "line_limit": 1, "padding_top": 4],
    ["type": "text", "text": "${developer}", "font_size": 12, "color": "secondary", "line_limit": 1],
    ["type": "row", "spacing": 3, "blocks": [
        ["type": "text", "text": "${version_label}", "font_size": 12, "color": "warning",
         "line_limit": 1, "show_for_status": removalStatuses],
        ["type": "text", "text": "${version_label}", "font_size": 12, "color": "secondary",
         "line_limit": 1, "hide_for_status": removalStatuses],
        ["type": "text", "text": "${display_version_and_size}", "font_size": 12,
         "color": "secondary", "line_limit": 1],
    ] as [[String: Any]]],
    ["type": "row", "spacing": 4, "blocks": [
        ["type": "text", "text": "${status_text}", "font_size": 12, "color": "warning",
         "line_limit": 1, "show_for_status": highlightedStatuses],
        ["type": "text", "text": "${status_text}", "font_size": 12, "color": "secondary",
         "line_limit": 1, "hide_for_status": highlightedStatuses],
        ["type": "link", "url": "munki://updates", "label": "${UpdatesLabel}",
         "show_for_status": pendingStatuses, "blocks": [
             ["type": "image", "source": "static/FollowLink.png", "width": 12, "height": 12, "padding_top": 2],
         ] as [[String: Any]]],
        ["type": "spinner", "show_for_status": busyStatuses],
    ] as [[String: Any]]],
    ["type": "button", "action": "item_action", "text": "${short_action_text}",
     "uppercase": true, "padding_top": 10],
]

final class MyItemsPage: NativePage {
    init() {
        super.init(name: "myitems", layoutName: "myitems", sidebarURL: .myItems,
                   defaultLayout: defaultMyItemsLayout)
    }

    override func contents() -> NativePageContents {
        var contents = NativePageContents()
        contents.values = [
            "my_items_header_label": MSCLocalizedString(
                "My Items", comment: "My Items label"),
            "primary_results_text": MSCLocalizedString(
                "You have no selected software.",
                comment: "No Installed Software primary text"),
            "secondary_results_text": MSCLocalizedString(
                "Select software to install.",
                comment: "No Installed Software secondary text"),
        ]
        var names = Set<String>()
        contents.lists[""] = getMyItemsList()
            .sorted {
                $0["display_name_lower"] as? String ?? "" < $1["display_name_lower"] as? String ?? ""
            }
            .filter { names.insert($0["name"] as? String ?? "").inserted }
        return contents
    }
}
