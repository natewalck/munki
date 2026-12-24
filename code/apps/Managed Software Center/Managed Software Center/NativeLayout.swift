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

    init(_ text: String) {
        var segments = [Segment]()
        var remaining = Substring(text)
        while let start = remaining.range(of: "${"),
              let end = remaining.range(of: "}", range: start.upperBound ..< remaining.endIndex)
        {
            if start.lowerBound > remaining.startIndex {
                segments.append(.literal(String(remaining[..<start.lowerBound])))
            }
            segments.append(.placeholder(String(remaining[start.upperBound ..< end.lowerBound])))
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

struct LayoutStyle {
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
    let height: Double?
    let lineLimit: Int?
    let uppercase: Bool

    init(_ source: [String: Any]) {
        func number(_ key: String) -> Double? {
            guard let value = (source[key] as? NSNumber)?.doubleValue,
                  value.isFinite, value >= 0
            else { return nil }
            return value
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
        height = number("height")
        lineLimit = number("line_limit").flatMap { $0 >= 1 && $0 <= 1000 ? Int($0) : nil }
        uppercase = (source["uppercase"] as? NSNumber)?.boolValue ?? false
    }
}

struct LayoutBlock: Identifiable {
    enum Kind: String {
        case text, image, link, button, row, column, list, divider, spinner
    }

    enum Action: String {
        /// Install, remove, update or cancel, depending on the item's status
        case itemAction = "item_action"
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
    let action: Action?
    /// Contents of a row, column or link, or the layout of each item in a list
    let blocks: [LayoutBlock]
    /// What a list shows when it has no items
    let emptyBlocks: [LayoutBlock]
    /// Fixed number of columns for a list. By default this follows the window's width.
    let columns: Int?
    let style: LayoutStyle
    private let showForStatus: Set<String>?
    private let hideForStatus: Set<String>

    /// Returns nil for blocks we don't recognize, so that a layout written for a
    /// newer version still loads.
    init?(_ source: [String: Any], id: Int, localize: (String) -> String) {
        guard let kind = Kind(rawValue: source["type"] as? String ?? "") else {
            return nil
        }
        func text(_ key: String) -> LayoutText {
            return LayoutText(source[key] as? String ?? "")
        }
        func localizedText(_ key: String) -> LayoutText {
            let value = source[key] as? String ?? ""
            return LayoutText(value.isEmpty ? value : localize(value))
        }
        let action = Action(rawValue: source["action"] as? String ?? "")
        if kind == .button, action == nil {
            return nil
        }
        self.id = id
        self.kind = kind
        self.action = action
        self.text = localizedText("text")
        self.source = text("source")
        url = text("url")
        label = localizedText("label")
        blocks = LayoutBlock.parse(source["blocks"], localize: localize)
        emptyBlocks = LayoutBlock.parse(source["empty_blocks"], localize: localize)
        columns = (source["columns"] as? NSNumber).flatMap {
            (1 ... 12).contains($0.intValue) ? $0.intValue : nil
        }
        style = LayoutStyle(source)
        showForStatus = (source["show_for_status"] as? [String]).map { Set($0) }
        hideForStatus = Set(source["hide_for_status"] as? [String] ?? [])
    }

    static func parse(_ source: Any?, localize: (String) -> String) -> [LayoutBlock] {
        guard let sources = source as? [Any] else { return [] }
        return sources.enumerated().compactMap { index, element in
            guard let dictionary = element as? [String: Any] else { return nil }
            return LayoutBlock(dictionary, id: index, localize: localize)
        }
    }

    func isVisible(forStatus status: String) -> Bool {
        if let showForStatus, !showForStatus.contains(status) {
            return false
        }
        return !hideForStatus.contains(status)
    }

    /// Names of all placeholders used by this block and the blocks inside it
    var placeholders: Set<String> {
        var names = Set([text, source, url, label].flatMap { $0.placeholders })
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
    let id: String
    let status: String
    let values: [String: String]
}

/// Removes markup from text that was written for our HTML pages
func plainText(fromHTML html: String) -> String {
    guard html.contains(where: { $0 == "<" || $0 == "&" }) else { return html }
    var text = html.replacingOccurrences(
        of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
    text = text.replacingOccurrences(
        of: "</?[A-Za-z][^>]*>", with: "", options: .regularExpression)
    // &amp; has to be last, so that "&amp;lt;" becomes "&lt;" and not "<"
    let entities = [
        ("&nbsp;", " "), ("&bull;", "•"), ("&lt;", "<"), ("&gt;", ">"),
        ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&"),
    ]
    for (entity, character) in entities {
        text = text.replacingOccurrences(of: entity, with: character)
    }
    return text
}
