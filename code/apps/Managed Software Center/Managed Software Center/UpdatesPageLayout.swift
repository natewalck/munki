//
//  UpdatesPageLayout.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

// The built-in layout of the Updates page. Admins can replace it with the
// "updates" key of the CustomPages preference.

let defaultUpdatesLayout: [String: Any] = [
    "blocks": [
        ["type": "text", "text": "${UpdatesLabel}",
         "font_size": 32, "font_weight": "bold", "padding_bottom": 8],
        ["type": "divider"],
        section(.appleUpdates,
                count: "${apple_update_count}",
                warning: "apple_update_warning_text",
                controls: [
                    ["type": "button", "action": "show_apple_updates",
                     "text": "${show_apple_updates_label}"].merging(headerButtonStyle) { $1 },
                ],
                row: appleUpdateRow),
        pendingUpdatesHeader,
        ["type": "divider"],
        statusResults,
        gapWithoutUpdates,
        ["type": "list", "items": UpdatesSection.updates.rawValue, "blocks": [updateRow]]
            .merging(updateListStyle) { $1 },
        section(.problemUpdates, count: "${problem_updates_header_message}", row: updateRow),
        section(.otherUpdates, count: "${other_updates_header_message}", row: updateRow),
        section(.suggestedRemovals,
                count: "${optional_uninstalls_header_message}",
                info: "${optional_uninstalls_more_info_text}",
                row: updateRow),
    ] as [[String: Any]],
]

private let headerButtonStyle: [String: Any] = [
    "uppercase": true, "height": 30, "min_width": 90, "font_size": 11,
    "color": "#FFFFFF", "background_color": "#077BFF",
]

private let updateListStyle: [String: Any] = [
    // two columns, or three in a window at least 1280 points wide
    "column_breakpoints": [0, 0, 1280], "column_spacing": 40, "row_dividers": true,
    "padding_top": 12,
]

/// Makes a header as tall as its button, so that headers without one look the same
private let headerTextStyle: [String: Any] = ["padding_top": 6, "padding_bottom": 5]

private let pendingUpdatesHeader: [String: Any] = [
    "type": "row", "spacing": 8, "padding_top": 12, "padding_bottom": 12, "blocks": [
        ["type": "column", "blocks": [
            ["type": "row", "spacing": 8, "blocks": [
                ["type": "spinner", "show_if": "checking"],
                ["type": "text", "text": "${update_count}", "font_size": 16, "font_weight": "semibold"],
                ["type": "text", "text": "${warning_text}", "font_size": 16, "font_weight": "semibold",
                 "color": "warning", "show_if": "warning_text"],
            ] as [[String: Any]]],
        ] as [[String: Any]]].merging(headerTextStyle) { $1 },
        ["type": "button", "action": "update_all", "text": "${install_btn_label}",
         "show_if": "show_update_button", "disable_if": "update_button_disabled"]
            .merging(headerButtonStyle) { $1 },
    ] as [[String: Any]],
]

/// Shown while Munki is busy, or if there is nothing to list
private let statusResults: [String: Any] = [
    "type": "column", "alignment": "center", "show_if": "primary_status_text",
    "padding_top": 100, "padding_bottom": 100, "blocks": [
        ["type": "text", "text": "${primary_status_text}", "alignment": "center",
         "font_size": 20, "font_weight": "bold", "padding_bottom": 6],
        ["type": "text", "text": "${secondary_status_text}", "alignment": "center",
         "font_size": 14, "color": "secondary"],
        ["type": "progress", "value": "${progress}", "label": "${primary_status_text}", "width": 300,
         "padding_top": 8, "show_if": "checking"],
    ] as [[String: Any]],
]

/// Keeps the other sections away from the header if there are no pending updates
private let gapWithoutUpdates: [String: Any] = [
    "type": "column", "hide_if": "primary_status_text", "blocks": [
        ["type": "column", "height": 20, "hide_if": "has_updates"],
    ] as [[String: Any]],
]

private func updateIcon(link: String) -> [String: Any] {
    // wider than the icon, to keep the text away from it
    return ["type": "column", "width": 74, "blocks": [
        ["type": "link", "url": link, "label": "${display_name}", "blocks": [
            ["type": "image", "source": "${icon}", "width": 64, "height": 64],
        ] as [[String: Any]]],
    ] as [[String: Any]]]
}

private let updateName: [String: Any] = [
    "type": "link", "text": "${display_name}", "url": "${detail_link}",
    "font_size": 15, "line_limit": 1, "padding_top": 4,
]

private let updateVersion: [String: Any] = [
    "type": "row", "spacing": 3, "blocks": [
        ["type": "text", "text": "${version_label}", "font_size": 12, "color": "warning",
         "line_limit": 1, "show_for_status": ["will-be-removed", "removal-requested"]],
        ["type": "text", "text": "${version_label}", "font_size": 12, "color": "secondary",
         "line_limit": 1, "hide_for_status": ["will-be-removed", "removal-requested"]],
        ["type": "text", "text": "${display_version_and_size}", "font_size": 12,
         "color": "secondary", "line_limit": 1],
    ] as [[String: Any]],
]

private let updateRestartAction: [String: Any] = [
    "type": "row", "spacing": 4, "show_if": "restart_action_text", "blocks": [
        ["type": "text", "text": "${restart_action_text}", "font_size": 12, "color": "warning",
         "line_limit": 1],
        ["type": "image", "source": "static/RestartReq.png", "width": 14, "height": 14,
         "show_if": "requires_restart"],
        ["type": "image", "source": "static/LogOutReq.png", "width": 14, "height": 14,
         "show_if": "requires_logout"],
    ] as [[String: Any]],
]

private let updateDescription: [String: Any] = [
    "type": "formatted_text", "text": "${description_without_images}", "font_size": 14, "line_limit": 2,
    "more_label": "${more_link_text}", "more_text": "${version_label} ${display_version_and_size}",
    "padding_bottom": 15,
]

private let updateRow: [String: Any] = [
    "type": "column", "padding_top": 15, "blocks": [
        ["type": "row", "spacing": 10, "padding_bottom": 2, "blocks": [
            updateIcon(link: "${detail_link}"),
            ["type": "column", "spacing": 1, "blocks": [
                updateName,
                ["type": "text", "text": "${developer}", "font_size": 12, "color": "secondary",
                 "line_limit": 1, "show_if": "developer"],
                updateVersion,
                updateRestartAction,
            ] as [[String: Any]]],
            ["type": "button", "action": "item_action", "text": "${short_action_text}",
             "uppercase": true, "padding_top": 2, "hide_if": "hide_cancel_button"],
            ["type": "button", "action": "download_anyway", "text": "${low_data_action_text}",
             "uppercase": true, "padding_top": 2, "hide_if": "hide_low_data_button"],
        ] as [[String: Any]]],
        updateDescription,
    ] as [[String: Any]],
]

private let appleUpdateRow: [String: Any] = [
    "type": "column", "padding_top": 15, "blocks": [
        ["type": "row", "spacing": 10, "padding_bottom": 2, "blocks": [
            updateIcon(link: "munki://appleupdates"),
            ["type": "column", "spacing": 1, "blocks": [
                updateName.merging(["url": "munki://appleupdates"]) { $1 },
                updateVersion,
                updateRestartAction,
            ] as [[String: Any]]],
        ] as [[String: Any]]],
        updateDescription,
    ] as [[String: Any]],
]

/// A header and a list, shown only if the list has items
private func section(_ section: UpdatesSection,
                     count: String,
                     warning: String? = nil,
                     info: String? = nil,
                     controls: [[String: Any]] = [],
                     row: [String: Any]) -> [String: Any]
{
    var title: [[String: Any]] = [
        ["type": "text", "text": count, "font_size": 16, "font_weight": "semibold"],
    ]
    if let warning {
        title.append(["type": "text", "text": "${\(warning)}", "font_size": 16, "font_weight": "semibold",
                      "color": "warning", "show_if": warning])
    }
    if let info {
        title.append(["type": "info", "text": info, "label": count, "font_size": 16, "color": "#077BFF"])
    }
    let header: [[String: Any]] = [
        ["type": "column", "blocks": [
            ["type": "row", "spacing": 8, "blocks": title] as [String: Any],
        ]].merging(headerTextStyle) { $1 },
    ]
    return [
        "type": "column", "show_if": "has_" + section.rawValue, "padding_bottom": 20, "blocks": [
            ["type": "row", "spacing": 8, "padding_top": 12, "padding_bottom": 12,
             "blocks": header + controls],
            ["type": "divider"],
            ["type": "list", "items": section.rawValue, "blocks": [row]]
                .merging(updateListStyle) { $1 },
        ] as [[String: Any]],
    ]
}
