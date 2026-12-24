//
//  SoftwarePage.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

// Contents of the native Software page, which is also used for one category, for one
// developer, and for search results

/// Background of bands that go from one edge of the page to the other
let layoutBandColor = ["light": "#F1F1F8", "dark": "#303031"]

let defaultShowcaseLayout: [String: Any] = [
    "blocks": [
        ["type": "slideshow", "full_width": true, "height": 200, "slides": [
            ["source": "static/branding.jpg"],
            ["source": "static/branding1.jpg"],
            ["source": "static/branding2.jpg"],
        ]] as [String: Any],
    ],
]

private let defaultSoftwareLayout: [String: Any] = [
    "blocks": [
        ["type": "column", "full_width": true, "background_color": layoutBandColor,
         "show_if": "has_categories", "padding_top": 10, "blocks": [
             ["type": "divider"],
             ["type": "link_list", "items": "categories", "text": "${category_name}",
              "url": "${category_link}", "separator": "  |  ", "font_size": 12,
              "alignment": "center", "padding_top": 12, "padding_bottom": 12],
         ] as [[String: Any]]],
        ["type": "text", "text": "${header_text}", "font_size": 32, "font_weight": "bold",
         "line_limit": 1, "padding_top": 28, "padding_bottom": 8],
        ["type": "divider"],
        ["type": "list", "blocks": [defaultSoftwareRow()], "empty_blocks": defaultNoItemsBlocks],
    ] as [[String: Any]],
]

/// What the Software and Categories pages show if there are no items
let defaultNoItemsBlocks: [[String: Any]] = [
    ["type": "text", "text": "${primary_results_text}", "alignment": "center",
     "font_size": 20, "font_weight": "bold", "padding_top": 100, "padding_bottom": 6],
    ["type": "text", "text": "${secondary_results_text}", "alignment": "center",
     "font_size": 14, "color": "secondary", "padding_bottom": 100],
]

/// Statuses that the button already tells, so there is no status line
private let hiddenStatuses = ["not-installed", "installing", "removing"]
private let installedStatuses = ["installed", "installed-not-removable"]

/// An item on the Software page. Also used for related items on the detail page.
func defaultSoftwareRow(button: [String: Any] = [:]) -> [String: Any] {
    let button: [String: Any] = [
        "type": "button", "action": "item_action", "text": "${short_action_text}",
        "uppercase": true, "padding_top": 10,
    ].merging(button) { $1 }
    let details: [[String: Any]] = [
        ["type": "link", "text": "${display_name}", "url": "${detail_link}",
         "font_size": 15, "line_limit": 1, "padding_top": 4],
        ["type": "text", "text": "${category_and_developer}", "font_size": 12,
         "color": "secondary", "line_limit": 1],
        ["type": "row", "spacing": 4, "blocks": [
            // keeps the button in the same place
            ["type": "text", "text": " ", "font_size": 12, "show_for_status": hiddenStatuses],
            ["type": "text", "text": "${status_text}", "font_size": 12, "color": "warning",
             "line_limit": 1, "show_for_status": highlightedStatuses],
            ["type": "text", "text": "${status_text}", "font_size": 12, "line_limit": 1,
             "show_for_status": installedStatuses],
            ["type": "text", "text": "${status_text}", "font_size": 12, "color": "secondary",
             "line_limit": 1,
             "hide_for_status": hiddenStatuses + highlightedStatuses + installedStatuses],
            ["type": "link", "url": "munki://updates", "label": "${UpdatesLabel}",
             "show_for_status": pendingStatuses, "blocks": [
                 ["type": "image", "source": "static/FollowLink.png", "width": 12, "height": 12,
                  "padding_top": 2],
             ] as [[String: Any]]],
            ["type": "spinner", "show_for_status": busyStatuses],
        ] as [[String: Any]]],
        button,
    ]
    return ["type": "row", "spacing": 20, "padding_top": 15, "blocks": [
        ["type": "link", "url": "${detail_link}", "label": "${display_name}", "blocks": [
            ["type": "image", "source": "${icon}", "width": 90, "height": 90],
        ] as [[String: Any]]],
        ["type": "column", "blocks": [
            ["type": "column", "height": 108, "spacing": 1, "blocks": details],
            ["type": "divider"],
        ] as [[String: Any]]],
    ] as [[String: Any]]]
}

final class SoftwarePage: NativePage {
    enum Selection {
        /// Featured items if there are any, or else all items
        case standard
        case category(String)
        case developer(String)
        case search(String)
    }

    private let selection: Selection

    init(name: String, selection: Selection) {
        self.selection = selection
        let sidebarURL: MunkiURL
        if case .category = selection {
            sidebarURL = .categories
        } else {
            sidebarURL = .software
        }
        super.init(name: name, layoutName: "software", sidebarURL: sidebarURL,
                   defaultLayout: defaultSoftwareLayout)
    }

    override var hasShowcase: Bool { return true }

    override var isSearch: Bool {
        if case .search = selection { return true }
        return false
    }

    override func contents() -> NativePageContents? {
        let allItems = getOptionalInstallItems()
        let categories = Set(allItems.compactMap { $0["category"] as? String }).sorted()
        var contents = NativePageContents()
        contents.values = emptyListTexts
        contents.values["has_categories"] = categories.isEmpty ? "" : "1"
        contents.lists["categories"] = categories.map { categoryItem($0) }

        let items: [OptionalItem]
        switch selection {
        case .standard:
            let featuredItems = allItems.filter { pythonishBool($0["featured"]) }
            items = featuredItems.isEmpty ? allItems : featuredItems
            contents.values["header_text"] = featuredItems.isEmpty
                ? MSCLocalizedString("All items", comment: "AllItemsHeaderText")
                : MSCLocalizedString("Featured items", comment: "FeaturedItemsHeaderText")
        case let .category(category):
            items = allItems.filter { $0.value("category", isEqualTo: category) }
            contents.values["header_text"] = category
        case let .developer(developer):
            items = allItems.filter { $0.value("developer", isEqualTo: developer) }
            contents.values["header_text"] = developer
        case let .search(text):
            msc_debug_log("Filtering on \(text)")
            let text = text.lowercased()
            items = allItems.filter { item in
                ["display_name", "description", "developer", "category"].contains {
                    (item[$0] as? String ?? "").lowercased().contains(text)
                }
            }
            contents.values["header_text"] = "Search results for \(text)" // TO-DO: localize?
        }
        contents.lists[""] = sortedByDisplayName(items)
        return contents
    }

    private var emptyListTexts: [String: String] {
        let primary, secondary: String
        switch selection {
        case .search:
            primary = MSCLocalizedString(
                "Your search had no results.",
                comment: "No Search Results primary text")
            secondary = MSCLocalizedString(
                "Try searching again.", comment: "No Search Results secondary text")
        case .category:
            primary = MSCLocalizedString(
                "There are no items in this category.",
                comment: "No Category Results primary text")
            secondary = MSCLocalizedString(
                "Try selecting another category.",
                comment: "No Category Results secondary text")
        case .developer:
            primary = MSCLocalizedString(
                "There are no items from this developer.",
                comment: "No Developer Results primary text")
            secondary = MSCLocalizedString(
                "Try selecting another developer.",
                comment: "No Developer Results secondary text")
        case .standard:
            return noAvailableItemsTexts()
        }
        return ["primary_results_text": primary, "secondary_results_text": secondary]
    }
}

private extension GenericItem {
    func value(_ key: String, isEqualTo text: String) -> Bool {
        return (self[key] as? String ?? "").lowercased() == text.lowercased()
    }
}

func noAvailableItemsTexts() -> [String: String] {
    return [
        "primary_results_text": MSCLocalizedString(
            "There are no available software items.",
            comment: "No Items primary text"),
        "secondary_results_text": MSCLocalizedString(
            "Try again later.",
            comment: "No Items secondary text"),
    ]
}

/// An item that stands for a category
func categoryItem(_ category: String) -> GenericItem {
    let item = GenericItem()
    item["name"] = category
    item["category_name"] = category
    item["category_link"] = "munki://category-\(quote(category)).html"
    return item
}

func sortedByDisplayName<Item: GenericItem>(_ items: [Item]) -> [Item] {
    return items.sorted {
        $0["display_name_lower"] as? String ?? "" < $1["display_name_lower"] as? String ?? ""
    }
}

/// Puts items in a random order that stays the same as long as the page exists, so that
/// nothing moves when the page is refreshed
struct StableShuffle {
    private var ranks = [String: UInt32]()

    mutating func callAsFunction<Item: GenericItem>(_ items: [Item]) -> [Item] {
        for item in items {
            let name = item["name"] as? String ?? ""
            if ranks[name] == nil {
                ranks[name] = UInt32.random(in: 0 ... .max)
            }
        }
        return items.sorted {
            ranks[$0["name"] as? String ?? "", default: 0] < ranks[$1["name"] as? String ?? "", default: 0]
        }
    }
}
