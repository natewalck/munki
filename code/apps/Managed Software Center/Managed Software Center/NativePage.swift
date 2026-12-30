//
//  NativePage.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import AppKit

/// What a native page shows right now
struct NativePageContents {
    /// What VoiceOver calls the page. Not shown on the page itself.
    var title = ""
    /// The item the page is about, if it is about just one
    var item: GenericItem?
    /// Values that belong to the page. These win over the values of `item`.
    var values = [String: String]()
    /// Items for each list. The page's main list has an empty name.
    var lists = [String: [GenericItem]]()
}

/// Knows what is on a native page, but not how it looks. Subclass this for each kind of page.
class NativePage {
    /// Name used in links and by load_page(), such as "myitems" or "detail-Firefox"
    let name: String
    /// Name used by the CustomPages preference and in accessibility identifiers,
    /// such as "myitems" or "detail"
    let layoutName: String
    /// The address that is highlighted in the sidebar if the page itself isn't there
    let sidebarURL: MunkiURL?
    private let defaultLayout: [String: Any]
    private var pageValues = [String: String]()

    /// Nil until the page is first shown
    private(set) var model: NativePageModel?
    var view: NSView?

    init(name: String, layoutName: String, sidebarURL: MunkiURL?, defaultLayout: [String: Any]) {
        self.name = name
        self.layoutName = layoutName
        self.sidebarURL = sidebarURL
        self.defaultLayout = defaultLayout
    }

    var url: String { return "munki://" + name }

    // MARK: For subclasses

    /// Called each time the page is shown or refreshed. Returns nil if there is nothing with
    /// the page's name.
    func contents() -> NativePageContents? {
        return nil
    }

    /// True if the page starts with the banner
    var hasShowcase: Bool { return false }

    var hasFooter: Bool { return true }

    /// True for search results. A new search takes the place of the previous one, since
    /// we search while the user types.
    var isSearch: Bool { return false }

    /// Called when the user clicks a button
    func performAction(_ action: LayoutBlock.Action, for item: LayoutItem,
                       in controller: MainWindowController)
    {
        switch action {
        case .itemAction:
            controller.actionButtonClicked(item.name)
        case .downloadAnyway:
            controller.downloadAnywayButtonClicked(item.name)
        case .updateAll:
            controller.installButtonClicked()
        case .showAppleUpdates:
            controller.showAppleUpdatesButtonClicked()
        }
    }

    // MARK: Updating

    /// Displays the current contents, layout and wording.
    /// - Parameter animated: True to fade items that were added or removed
    func refresh(in controller: MainWindowController, animated: Bool = false) {
        let foundContents = self.contents()
        let contents = foundContents ?? notFoundContents()
        let isFound = foundContents != nil
        let content = NativePageModel.Content(
            name: isFound ? layoutName : "notfound",
            title: contents.title,
            showcase: hasShowcase ? sharedLayout("showcase", defaultLayout: defaultShowcaseLayout) : nil,
            layout: isFound ? nativeLayout(forPage: layoutName, defaultLayout: defaultLayout)
                : nativeLayout(forPage: "notfound", defaultLayout: notFoundLayout),
            footer: hasFooter || !isFound ? sharedLayout("footer", defaultLayout: defaultFooterLayout) : nil,
            revision: (model?.content.revision ?? 0) + 1
        )
        let placeholders = content.placeholders
        let labels = GenericItem()
        labels.addGeneralLabels()
        pageValues = labels.my.compactMapValues { $0 as? String }
            .merging(contents.values) { $1 }
        let pageItem: LayoutItem
        if let item = contents.item {
            pageItem = layoutItem(from: item, id: item["name"] as? String ?? "",
                                  placeholders: placeholders, pageValues: pageValues)
                .replacingValues(with: pageValues)
        } else {
            pageItem = LayoutItem(id: "", name: "", status: "", values: pageValues)
        }
        let lists = contents.lists.mapValues { items in
            layoutItems(from: items, placeholders: placeholders, pageValues: pageValues)
        }
        if let model {
            model.show(content, pageItem: pageItem, lists: lists, animated: animated)
            return
        }
        model = NativePageModel(
            content: content,
            pageItem: pageItem,
            lists: lists,
            performAction: { [weak self, weak controller] action, item in
                guard let self, let controller else { return }
                self.performAction(action, for: item, in: controller)
            },
            openLink: { [weak controller] link in
                controller?.openNativePageLink(link)
            }
        )
    }

    /// Displays the current values and status of one item, wherever it is on the page
    func update(_ item: GenericItem) {
        guard let model, let name = item["name"] as? String else { return }
        let placeholders = model.content.placeholders
        if model.page.item.name == name {
            model.page.item = layoutItem(from: item, id: model.page.item.id,
                                         placeholders: placeholders, pageValues: pageValues)
                .replacingValues(with: pageValues)
        }
        for list in model.lists.values {
            for (index, oldItem) in list.items.enumerated() where oldItem.name == name {
                let newItem = layoutItem(from: item, id: oldItem.id,
                                         placeholders: placeholders, pageValues: pageValues)
                if newItem != oldItem {
                    list.items[index] = newItem
                }
            }
        }
    }

    /// Replaces some of the page's own values. Lists are not drawn again, so this can be
    /// called often, but items in lists see the new values only after the next refresh.
    func setPageValues(_ values: [String: String]) {
        pageValues.merge(values) { $1 }
        guard let model else { return }
        let newItem = model.page.item.replacingValues(with: values)
        if newItem != model.page.item {
            model.page.item = newItem
        }
    }
}

// MARK: Layouts

private let defaultFooterLayout: [String: Any] = [
    "blocks": [
        ["type": "divider"],
        ["type": "row", "spacing": 5, "padding_top": 9, "padding_bottom": 9, "blocks": [
            ["type": "link", "text": "${SoftwareLabel}", "url": "munki://category-all", "font_size": 10],
            ["type": "text", "text": "|", "font_size": 10],
            ["type": "link", "text": "${CategoriesLabel}", "url": "munki://categories", "font_size": 10],
            ["type": "text", "text": "|", "font_size": 10],
            ["type": "link", "text": "${UpdatesLabel}", "url": "munki://updates", "font_size": 10],
        ] as [[String: Any]]],
    ] as [[String: Any]],
]

private let notFoundLayout: [String: Any] = [
    "blocks": [
        ["type": "text", "text": "${item_not_found_title}",
         "font_size": 32, "font_weight": "bold", "padding_bottom": 8],
        ["type": "divider"],
        ["type": "column", "alignment": "center", "padding_top": 100, "blocks": [
            ["type": "text", "text": "${item_not_found_message}", "alignment": "center",
             "font_size": 20, "font_weight": "bold"],
        ] as [[String: Any]]],
    ] as [[String: Any]],
]

private func notFoundContents() -> NativePageContents {
    let title = MSCLocalizedString("Not Found", comment: "Item Not Found title")
    return NativePageContents(title: title, values: [
        "item_not_found_title": title,
        "item_not_found_message": MSCLocalizedString(
            "Cannot display the requested item.", comment: "Item Not Found message"),
    ])
}

/// Returns the layout of something that is on several pages, or nil if the admin has
/// removed it by leaving its list of blocks empty
private func sharedLayout(_ name: String, defaultLayout: [String: Any]) -> NativeLayout? {
    let customPages = munkiPref("CustomPages") as? [String: Any]
    if let customPage = customPages?[name] as? [String: Any],
       let blocks = customPage["blocks"] as? [Any], blocks.isEmpty
    {
        return nil
    }
    return nativeLayout(forPage: name, defaultLayout: defaultLayout)
}

/// Returns the admin's layout from the CustomPages preference, or else our own
private func nativeLayout(forPage page: String, defaultLayout: [String: Any]) -> NativeLayout {
    let customPages = munkiPref("CustomPages") as? [String: Any]
    if let customPage = customPages?[page] {
        if let layout = NativeLayout(customPage, localize: MSCLocalizedRuntimeString) {
            return layout
        }
        msc_debug_log("Ignoring the \(page) entry in CustomPages: it has no blocks we can show")
    }
    guard let layout = NativeLayout(defaultLayout) else {
        fatalError("The built-in layout for \(page) is not valid")
    }
    return layout
}

// MARK: Items

private func layoutItems(from items: [GenericItem],
                         placeholders: Set<String>,
                         pageValues: [String: String]) -> [LayoutItem]
{
    var counts = [String: Int]()
    return items.map { item in
        let name = item["name"] as? String ?? ""
        let count = (counts[name] ?? 0) + 1
        counts[name] = count
        return layoutItem(from: item, id: count == 1 ? name : "\(name)#\(count)",
                          placeholders: placeholders, pageValues: pageValues)
    }
}

/// Takes a snapshot of the values the layout needs from an item
private func layoutItem(from item: GenericItem,
                        id: String,
                        placeholders: Set<String>,
                        pageValues: [String: String]) -> LayoutItem
{
    // page values, such as ${UpdatesLabel}, can be used inside items as well
    var values = pageValues
    for placeholder in placeholders {
        if let value = layoutValue(placeholder, of: item) {
            values[placeholder] = value
        }
    }
    return LayoutItem(id: id, name: item["name"] as? String ?? "",
                      status: item.raw_status, values: values)
}

private func layoutValue(_ placeholder: String, of item: GenericItem) -> String? {
    if placeholder == "display_version_and_size" {
        return displayVersionAndSize(of: item)
    }
    if placeholder.hasPrefix(LayoutBlock.htmlPrefix) {
        let key = String(placeholder.dropFirst(LayoutBlock.htmlPrefix.count))
        guard let value = item[key] else { return nil }
        let text = String(describing: value)
        return keysWithHTML.contains(key) ? text : escapeHTML(text)
    }
    guard let value = item[placeholder] else { return nil }
    let text = String(describing: value)
    return keysWithHTML.contains(placeholder) ? plainText(fromHTML: text) : text
}

/// Item values that are written as HTML
private let keysWithHTML: Set<String> = [
    "description", "description_without_images", "raw_description",
    "dependency_description", "restart_action_text",
    "status_text", "short_action_text", "long_action_text", "myitem_action_text",
    "version_label",
]

private func displayVersionAndSize(of item: GenericItem) -> String {
    if item.status == .willBeRemoved {
        return ""
    }
    let version = item["display_version"] as? String ?? ""
    let size = item["size"] as? String ?? ""
    if (item["installed_size"] as? Int ?? 0) == 0 || size.isEmpty {
        return version
    }
    return version + " • " + size
}
