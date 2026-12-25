//
//  NativeLayout.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

// Describes the contents of a native (SwiftUI) page as a tree of simple blocks.
// Layouts come from our built-in defaults or from the CustomPages preference.
// See docs/managed_software_center/native_pages.md for the format.
//
// Nothing in this file knows about a specific page, or about SwiftUI.

/// A piece of text that may contain "${name}"-style placeholders
struct LayoutText: Equatable {
    private enum Segment: Equatable {
        case literal(String)
        case placeholder(String)
    }

    private let segments: [Segment]

    /// `prefix` is added to the names of all placeholders
    init(_ text: String, prefix: String = "") {
        var segments = [Segment]()
        var remaining = Substring(text)
        while let start = remaining.range(of: "${"),
              let end = remaining.range(of: "}", range: start.upperBound ..< remaining.endIndex)
        {
            if start.lowerBound > remaining.startIndex {
                segments.append(.literal(String(remaining[..<start.lowerBound])))
            }
            segments.append(.placeholder(prefix + remaining[start.upperBound ..< end.lowerBound]))
            remaining = remaining[end.upperBound...]
        }
        if !remaining.isEmpty {
            segments.append(.literal(String(remaining)))
        }
        self.segments = segments
    }

    var placeholders: [String] {
        return segments.compactMap {
            if case let .placeholder(name) = $0 { return name }
            return nil
        }
    }

    var isEmpty: Bool { return segments.isEmpty }

    /// Replaces the placeholders. Names with no value become empty strings.
    func resolved(with values: [String: String]) -> String {
        return segments.map {
            switch $0 {
            case let .literal(text): return text
            case let .placeholder(name): return values[name] ?? ""
            }
        }.joined()
    }
}

struct LayoutColor: Equatable {
    struct RGB: Equatable {
        let red: Double
        let green: Double
        let blue: Double

        /// Parses "#RRGGBB"
        init?(hex: String) {
            let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
            guard digits.count == 6,
                  digits.allSatisfy({ $0.isHexDigit }),
                  let value = UInt32(digits, radix: 16)
            else { return nil }
            red = Double((value >> 16) & 0xFF) / 255
            green = Double((value >> 8) & 0xFF) / 255
            blue = Double(value & 0xFF) / 255
        }
    }

    enum Name: String {
        case primary, secondary, accent, warning
    }

    enum Value: Equatable {
        case named(Name)
        case custom(light: RGB, dark: RGB)
    }

    let value: Value

    /// The same color in light and dark mode
    init(rgb: RGB) {
        value = .custom(light: rgb, dark: rgb)
    }

    /// Accepts a color name, "#RRGGBB", or a dictionary with "light" and "dark" hex values
    init?(_ source: Any?) {
        if let string = source as? String {
            if let name = Name(rawValue: string) {
                value = .named(name)
            } else if let rgb = RGB(hex: string) {
                value = .custom(light: rgb, dark: rgb)
            } else {
                return nil
            }
        } else if let pair = source as? [String: Any],
                  let light = RGB(hex: pair["light"] as? String ?? ""),
                  let dark = RGB(hex: pair["dark"] as? String ?? "")
        {
            value = .custom(light: light, dark: dark)
        } else {
            return nil
        }
    }
}

/// Sizes larger than any window would push everything else out of sight
private let maxLayoutSize = 4000.0

/// Returns nil if the value isn't a usable number of points
private func layoutSize(_ value: Any?) -> Double? {
    guard let size = (value as? NSNumber)?.doubleValue, (0 ... maxLayoutSize).contains(size) else {
        return nil
    }
    return size
}

struct LayoutStyle: Equatable {
    enum Alignment: String {
        case leading, center, trailing
    }

    enum Weight: String {
        case regular, medium, semibold, bold
    }

    let fontSize: Double?
    let fontWeight: Weight?
    let color: LayoutColor?
    let backgroundColor: LayoutColor?
    let alignment: Alignment
    let spacing: Double
    let paddingTop: Double
    let paddingBottom: Double
    let width: Double?
    let minWidth: Double?
    let height: Double?
    let lineLimit: Int?
    let uppercase: Bool
    /// True if the user can select the text
    let selectable: Bool
    /// True for rows and columns that reach the edges of the page
    let fullWidth: Bool
    /// False for columns that are only as wide as their contents
    let fillWidth: Bool

    init(_ source: [String: Any]) {
        func number(_ key: String) -> Double? {
            return layoutSize(source[key])
        }
        fontSize = number("font_size")
        fontWeight = Weight(rawValue: source["font_weight"] as? String ?? "")
        color = LayoutColor(source["color"])
        backgroundColor = LayoutColor(source["background_color"])
        alignment = Alignment(rawValue: source["alignment"] as? String ?? "") ?? .leading
        spacing = number("spacing") ?? 0
        paddingTop = number("padding_top") ?? 0
        paddingBottom = number("padding_bottom") ?? 0
        width = number("width")
        minWidth = number("min_width")
        height = number("height")
        lineLimit = number("line_limit").flatMap { $0 >= 1 && $0 <= 1000 ? Int($0) : nil }
        uppercase = (source["uppercase"] as? NSNumber)?.boolValue ?? false
        selectable = (source["selectable"] as? NSNumber)?.boolValue ?? false
        fullWidth = (source["full_width"] as? NSNumber)?.boolValue ?? false
        fillWidth = (source["fill_width"] as? NSNumber)?.boolValue ?? true
    }
}

/// How many columns a list or grid has
struct LayoutColumns: Equatable {
    /// Least page width for one column, two columns, and so on
    let breakpoints: [Double]
    let spacing: Double

    /// Same breakpoints as the HTML pages
    static let defaultBreakpoints: [Double] = [0, 0, 1000, 1400]

    init(_ source: [String: Any]) {
        if let columns = (source["columns"] as? NSNumber)?.intValue, (1 ... 12).contains(columns) {
            breakpoints = Array(repeating: 0, count: columns)
        } else if let numbers = source["column_breakpoints"] as? [NSNumber],
                  (1 ... 12).contains(numbers.count)
        {
            breakpoints = numbers.map { $0.doubleValue }
        } else {
            breakpoints = LayoutColumns.defaultBreakpoints
        }
        // leaves room for the columns even in the smallest window
        spacing = min(layoutSize(source["column_spacing"]) ?? 0, 200)
    }

    func count(forPageWidth width: Double) -> Int {
        return max(breakpoints.prefix { $0 <= width }.count, 1)
    }
}

struct LayoutBlock: Identifiable, Equatable {
    enum Kind: String {
        case text, image, link, button, row, column, list, grid, divider, spacer, spinner, progress, info
        case formattedText = "formatted_text"
        case linkList = "link_list"
        case slideshow
    }

    enum Action: String {
        /// Install, remove, update or cancel, depending on the item's status
        case itemAction = "item_action"
        /// Download an item that was put off because of a low data connection
        case downloadAnyway = "download_anyway"
        /// Install all updates, check for updates, or stop
        case updateAll = "update_all"
        case showAppleUpdates = "show_apple_updates"
    }

    struct Slide: Equatable {
        let source: LayoutText
        let url: LayoutText
        let label: LayoutText
    }

    /// Position among its siblings. Layouts never change once loaded, so this is stable.
    let id: Int
    let kind: Kind
    let text: LayoutText
    /// Where an image comes from
    let source: LayoutText
    /// Where a link goes
    let url: LayoutText
    /// Description for assistive technologies, for blocks that have no text
    let label: LayoutText
    /// How much of a progress bar is filled, from 0 to 100
    let value: LayoutText
    /// Name of the link that shows all of a text that was cut off, and
    /// what to show below the text
    let moreLabel: LayoutText
    let moreText: LayoutText
    let action: Action?
    /// Name of the list that a list block shows. Empty for the page's main list.
    let listName: String
    /// Contents of a row, column, grid or link, or the layout of each item in a list
    let blocks: [LayoutBlock]
    /// What a list shows when it has no items
    let emptyBlocks: [LayoutBlock]
    let columns: LayoutColumns
    /// Most rows a list shows, or nil for all
    let maxRows: Int?
    /// True if a list has a line between its rows
    let rowDividers: Bool
    /// What a link list has between its links
    let separator: String
    let slides: [Slide]
    /// Seconds before the next slide
    let interval: Double
    let style: LayoutStyle
    private let showForStatus: Set<String>?
    private let hideForStatus: Set<String>
    // names of values that have to be there, or must not be there
    private let showIf: String
    private let hideIf: String
    private let disableIf: String

    /// Returns nil for blocks we don't recognize, so that a layout written for a
    /// newer version still loads.
    init?(_ source: [String: Any], id: Int, localize: (String) -> String) {
        guard let kind = Kind(rawValue: source["type"] as? String ?? "") else {
            return nil
        }
        // formatted text is the only kind of block that understands HTML
        let prefix = kind == .formattedText ? LayoutBlock.htmlPrefix : ""
        func text(_ key: String) -> LayoutText {
            return LayoutText(source[key] as? String ?? "")
        }
        func localizedText(_ key: String, prefix: String = "") -> LayoutText {
            let value = source[key] as? String ?? ""
            return LayoutText(value.isEmpty ? value : localize(value), prefix: prefix)
        }
        let action = Action(rawValue: source["action"] as? String ?? "")
        if kind == .button, action == nil {
            return nil
        }
        self.id = id
        self.kind = kind
        self.action = action
        self.text = localizedText("text", prefix: prefix)
        self.source = text("source")
        url = text("url")
        label = localizedText("label")
        value = text("value")
        moreLabel = localizedText("more_label")
        moreText = localizedText("more_text")
        listName = source["items"] as? String ?? ""
        blocks = LayoutBlock.parse(source["blocks"], localize: localize)
        emptyBlocks = LayoutBlock.parse(source["empty_blocks"], localize: localize)
        columns = LayoutColumns(source)
        maxRows = (source["max_rows"] as? NSNumber).flatMap {
            (1 ... 1000).contains($0.intValue) ? $0.intValue : nil
        }
        rowDividers = (source["row_dividers"] as? NSNumber)?.boolValue ?? false
        separator = source["separator"] as? String ?? ""
        slides = (source["slides"] as? [Any] ?? []).compactMap { element in
            guard let slide = element as? [String: Any], let image = slide["source"] as? String else {
                return nil
            }
            return Slide(source: LayoutText(image),
                         url: LayoutText(slide["url"] as? String ?? ""),
                         label: LayoutText((slide["label"] as? String).map(localize) ?? ""))
        }
        let interval = (source["interval"] as? NSNumber)?.doubleValue ?? 7.5
        self.interval = interval.isFinite ? max(interval, 1) : 7.5
        style = LayoutStyle(source)
        showForStatus = (source["show_for_status"] as? [String]).map { Set($0) }
        hideForStatus = Set(source["hide_for_status"] as? [String] ?? [])
        showIf = source["show_if"] as? String ?? ""
        hideIf = source["hide_if"] as? String ?? ""
        disableIf = source["disable_if"] as? String ?? ""
    }

    /// Marks the placeholders whose values are wanted as HTML
    static let htmlPrefix = "html:"

    static func parse(_ source: Any?, localize: (String) -> String) -> [LayoutBlock] {
        guard let sources = source as? [Any] else { return [] }
        return sources.enumerated().compactMap { index, element in
            guard let dictionary = element as? [String: Any] else { return nil }
            return LayoutBlock(dictionary, id: index, localize: localize)
        }
    }

    func isVisible(for item: LayoutItem) -> Bool {
        if let showForStatus, !showForStatus.contains(item.status) {
            return false
        }
        return !hideForStatus.contains(item.status)
            && (showIf.isEmpty || item.hasValue(showIf))
            && !item.hasValue(hideIf)
    }

    /// True for text that looks like a heading, so that assistive technologies treat it as one
    var isHeading: Bool {
        return kind == .text && (style.fontSize ?? 0) >= 16
            && [.semibold, .bold].contains(style.fontWeight)
    }

    /// Statuses for which the item action button only shows information
    private static let inactiveStatuses: Set<String> = [
        "installed-not-removable", "unavailable", "installing",
        "must-be-installed", "update-must-be-installed", "removing",
    ]

    func isDisabled(for item: LayoutItem) -> Bool {
        if action == .itemAction, LayoutBlock.inactiveStatuses.contains(item.status) {
            return true
        }
        return item.hasValue(disableIf)
    }

    /// Names of all placeholders and values used by this block and the blocks inside it
    var placeholders: Set<String> {
        var texts = [text, source, url, label, value, moreLabel, moreText]
        for slide in slides {
            texts += [slide.source, slide.url, slide.label]
        }
        var names = Set(texts.flatMap { $0.placeholders })
        names.formUnion([showIf, hideIf, disableIf].filter { !$0.isEmpty })
        for block in blocks + emptyBlocks {
            names.formUnion(block.placeholders)
        }
        return names
    }
}

struct NativeLayout {
    let blocks: [LayoutBlock]
    /// Names of all placeholders used, so that we only look up the values we need
    let placeholders: Set<String>

    /// Returns nil if there is nothing usable in the source
    init?(_ source: Any?, localize: (String) -> String = { $0 }) {
        guard let dictionary = source as? [String: Any] else { return nil }
        let blocks = LayoutBlock.parse(dictionary["blocks"], localize: localize)
        guard !blocks.isEmpty else { return nil }
        self.blocks = blocks
        placeholders = blocks.reduce(into: Set<String>()) { $0.formUnion($1.placeholders) }
    }
}

/// The values one item (or the page itself) offers to a layout
struct LayoutItem: Identifiable, Equatable {
    /// Unique in its list. Empty for a page that isn't about one item.
    let id: String
    /// The Munki item's name. Differs from the id if a list has the same item twice.
    let name: String
    let status: String
    let values: [String: String]

    /// Empty for a page that isn't about one item
    var displayName: String {
        guard !id.isEmpty else { return "" }
        return hasValue("display_name") ? values["display_name"] ?? name : name
    }

    func hasValue(_ name: String) -> Bool {
        return !(values[name] ?? "").isEmpty
    }

    func replacingValues(with newValues: [String: String]) -> LayoutItem {
        return LayoutItem(id: id, name: name, status: status,
                          values: values.merging(newValues) { $1 })
    }
}

/// Removes markup from text that was written for our HTML pages
func plainText(fromHTML html: String) -> String {
    guard html.contains(where: { $0 == "<" || $0 == "&" }) else { return html }
    let text = html.replacingOccurrences(
        of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
    return decodingHTMLEntities(text.replacingOccurrences(
        of: "</?[A-Za-z][^>]*>", with: "", options: .regularExpression))
}
