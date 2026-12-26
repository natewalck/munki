//
//  CategoriesPage.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

// Contents of the native Categories page, which shows each category with some of its items

private let defaultCategoriesLayout: [String: Any] = [
    "blocks": [
        ["type": "text", "text": "${header_text}",
         "font_size": 32, "font_weight": "bold", "padding_bottom": 8],
        ["type": "divider"],
        ["type": "list", "blocks": [defaultCategoryRow], "empty_blocks": defaultNoItemsBlocks],
    ] as [[String: Any]],
]

private let categoryNameLink: [String: Any] = [
    "type": "link", "text": "${category_name}", "url": "${category_link}",
    "font_size": 15, "line_limit": 1,
]

private let categoryItemLinks: [[String: Any]] = (1 ... categoryItemCount).map { number in
    let item = "item\(number)_"
    return ["type": "link", "text": "${\(item)display_name}", "url": "${\(item)detail_link}",
            "show_if": item + "display_name", "font_size": 12, "color": "secondary",
            "line_limit": 1]
}

private let defaultCategoryRow: [String: Any] = [
    "type": "row", "spacing": 20, "padding_top": 15, "padding_bottom": 2, "blocks": [
        ["type": "link", "url": "${category_link}", "label": "${category_name}", "blocks": [
            ["type": "image", "source": "${item1_icon}", "width": 75, "height": 75],
        ] as [[String: Any]]],
        ["type": "column", "spacing": 1, "padding_top": 6,
         "blocks": [categoryNameLink] + categoryItemLinks],
    ] as [[String: Any]],
]

/// How many items each category shows
private let categoryItemCount = 3

final class CategoriesPage: NativePage {
    private var shuffle = StableShuffle()

    init() {
        super.init(name: "categories", layoutName: "categories", sidebarURL: .categories,
                   defaultLayout: defaultCategoriesLayout)
    }

    override func contents() -> NativePageContents? {
        var contents = NativePageContents()
        contents.values = noAvailableItemsTexts()
        contents.title = MSCLocalizedString("Categories", comment: "Categories label")
        contents.values["header_text"] = contents.title
        let items = Dictionary(grouping: getOptionalInstallItems()) { $0["category"] as? String ?? "" }
        contents.lists[""] = items.keys.sorted().map { category in
            let row = categoryItem(category)
            for (index, item) in shuffle(items[category] ?? []).prefix(categoryItemCount).enumerated() {
                let key = "item\(index + 1)_"
                row[key + "icon"] = item["icon"]
                row[key + "display_name"] = item["display_name"]
                row[key + "detail_link"] = item["detail_link"]
            }
            return row
        }
        return contents
    }
}
