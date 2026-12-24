//
//  FormattedText.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

// Turns the HTML that admins can use in descriptions into runs of formatted text and
// images. Understands what filtered_html() lets through; other tags are ignored.
// Nothing in this file knows about SwiftUI.

struct FormattedText: Equatable {
    struct Style: Equatable {
        var isBold = false
        var isItalic = false
        var isUnderlined = false
        var isStruckThrough = false
        var isMonospaced = false
        var isWarning = false
        var color: LayoutColor.RGB?
        var link: String?
    }

    struct Run: Equatable {
        var text: String
        var style: Style
    }

    struct Image: Equatable {
        let source: String
        let label: String
        let width: Double?
        let height: Double?
        let link: String?
    }

    enum Block: Equatable {
        case text([Run])
        case image(Image)
    }

    let blocks: [Block]

    init(html: String) {
        var parser = FormattedTextParser()
        parser.parse(html)
        blocks = parser.blocks
    }
}

private struct FormattedTextParser {
    private struct OpenTag {
        let name: String
        /// The style to return to at the end tag
        let style: FormattedText.Style
    }

    private(set) var blocks = [FormattedText.Block]()
    private var runs = [FormattedText.Run]()
    private var style = FormattedText.Style()
    private var openTags = [OpenTag]()
    /// True where a space would not be visible: at the start of a line or after a space
    private var skipsSpace = true
    /// True if the current line has an image and nothing after it
    private var isAfterImage = false
    private var isPreformatted: Bool { return openTags.contains { $0.name == "pre" } }

    private static let blockTags: Set<String> = [
        "p", "div", "blockquote", "pre", "center", "ul", "ol", "li", "dl", "dt", "dd", "hr",
        "h1", "h2", "h3", "h4", "h5", "h6", "section", "article", "header", "footer",
        "table", "caption", "tr",
    ]
    /// What is inside these isn't meant to be read
    private static let hiddenTags: Set<String> = ["script", "style", "title"]
    private static let voidTags: Set<String> = [
        "br", "hr", "img", "wbr", "input", "meta", "link", "source", "area", "col", "embed",
    ]

    mutating func parse(_ html: String) {
        var remaining = Substring(html)
        while let start = remaining.firstIndex(of: "<") {
            addText(remaining[..<start])
            remaining = remaining[start...]
            if remaining.hasPrefix("<!--") {
                let end = remaining.range(of: "-->")?.upperBound ?? remaining.endIndex
                remaining = remaining[end...]
                continue
            }
            let next = remaining.dropFirst().first
            let isTag = next == "/" || next == "!" || next.map { $0.isASCII && $0.isLetter } == true
            guard isTag, let end = FormattedTextParser.endOfTag(in: remaining) else {
                // just a "less than" sign
                addText("<")
                remaining = remaining.dropFirst()
                continue
            }
            let tag = String(remaining[remaining.index(after: start) ..< end])
            addTag(tag)
            remaining = remaining[remaining.index(after: end)...]
            let name = FormattedTextParser.name(ofTag: tag)
            if FormattedTextParser.hiddenTags.contains(name) {
                let endTag = remaining.range(of: "</" + name, options: .caseInsensitive)
                remaining = remaining[(endTag?.lowerBound ?? remaining.endIndex)...]
            }
        }
        addText(remaining)
        finishText()
    }

    /// Finds the ">" that ends a tag, ignoring any inside quotes
    private static func endOfTag(in text: Substring) -> Substring.Index? {
        var quote: Character?
        for index in text.indices {
            let character = text[index]
            if let openQuote = quote {
                if character == openQuote { quote = nil }
            } else if character == ">" {
                return index
            } else if character == "\"" || character == "'" {
                quote = character
            }
        }
        // a stray quote
        return text.firstIndex(of: ">")
    }

    // MARK: Text

    private mutating func addText(_ text: Substring) {
        if text.isEmpty { return }
        if isPreformatted {
            append(decodingHTMLEntities(String(text)))
            return
        }
        var result = ""
        for character in text {
            // a non-breaking space is not white space here
            if character == " " || character == "\n" || character == "\t" || character == "\r"
                || character == "\r\n"
            {
                if !skipsSpace { result.append(" ") }
                skipsSpace = true
            } else {
                result.append(character)
                skipsSpace = false
            }
        }
        append(decodingHTMLEntities(result))
    }

    private mutating func append(_ text: String) {
        if text.isEmpty { return }
        isAfterImage = false
        if let last = runs.last, last.style == style {
            runs[runs.count - 1].text += text
        } else {
            runs.append(FormattedText.Run(text: text, style: style))
        }
    }

    private mutating func addLineBreak() {
        if isAfterImage {
            // what follows an image starts on a new line in any case
            isAfterImage = false
            return
        }
        append("\n")
        skipsSpace = true
    }

    /// Block elements start on a line of their own
    private mutating func startLine() {
        if let last = runs.last, !last.text.hasSuffix("\n") {
            addLineBreak()
        }
    }

    private mutating func finishText() {
        // white space at the start and end isn't visible in HTML
        while let last = runs.last {
            let trimmed = last.text.replacingOccurrences(
                of: "[ \\n]+$", with: "", options: .regularExpression)
            if trimmed.isEmpty {
                runs.removeLast()
            } else {
                runs[runs.count - 1].text = trimmed
                break
            }
        }
        if !runs.isEmpty {
            blocks.append(.text(runs))
        }
        runs = []
        skipsSpace = true
    }

    // MARK: Tags

    /// The name at the start of a tag. Empty for an end tag.
    private static func name(ofTag tag: String) -> String {
        return tag.prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }.lowercased()
    }

    private mutating func addTag(_ tag: String) {
        if tag.hasPrefix("!") { return }
        let isEndTag = tag.hasPrefix("/")
        let name = FormattedTextParser.name(ofTag: isEndTag ? String(tag.dropFirst()) : tag)
        if name == "br" {
            addLineBreak()
            return
        }
        if FormattedTextParser.blockTags.contains(name) {
            startLine()
        }
        if !isEndTag, name == "td" || name == "th" {
            // keeps the cells of a table apart
            addText(" ")
        }
        if isEndTag {
            if let index = openTags.lastIndex(where: { $0.name == name }) {
                style = openTags[index].style
                openTags.removeSubrange(index...)
            }
            return
        }
        let attributes = FormattedTextParser.attributes(in: tag.dropFirst(name.count))
        if name == "img" {
            addImage(attributes)
            return
        }
        if FormattedTextParser.voidTags.contains(name) || tag.hasSuffix("/") {
            return
        }
        openTags.append(OpenTag(name: name, style: style))
        applyStyle(ofTag: name, attributes: attributes)
    }

    private mutating func applyStyle(ofTag name: String, attributes: [String: String]) {
        switch name {
        case "b", "strong", "h1", "h2", "h3", "h4", "h5", "h6", "th":
            style.isBold = true
        case "i", "em", "cite", "var", "dfn", "address":
            style.isItalic = true
        case "u", "ins":
            style.isUnderlined = true
        case "s", "strike", "del":
            style.isStruckThrough = true
        case "code", "tt", "kbd", "samp", "pre":
            style.isMonospaced = true
        case "a":
            if let link = attributes["href"], !link.isEmpty { style.link = link }
        case "font":
            if let color = FormattedTextParser.color(attributes["color"]) { style.color = color }
        default:
            break
        }
        if (attributes["class"] ?? "").split(separator: " ").contains("warning") {
            style.isWarning = true
        }
        for (property, value) in FormattedTextParser.cssProperties(attributes["style"] ?? "") {
            switch property {
            case "color":
                if let color = FormattedTextParser.color(value) { style.color = color }
            case "font-weight":
                style.isBold = value.hasPrefix("bold") || (Int(value) ?? 400) >= 600
            case "font-style":
                style.isItalic = value == "italic" || value == "oblique"
            case "text-decoration", "text-decoration-line":
                style.isUnderlined = value.contains("underline")
                style.isStruckThrough = value.contains("line-through")
            default:
                break
            }
        }
    }

    private mutating func addImage(_ attributes: [String: String]) {
        guard let source = attributes["src"], !source.isEmpty else { return }
        finishText()
        func size(_ name: String) -> Double? {
            guard let value = Double((attributes[name] ?? "").replacingOccurrences(of: "px", with: "")),
                  value.isFinite, value > 0
            else { return nil }
            return value
        }
        blocks.append(.image(FormattedText.Image(
            source: source,
            label: attributes["alt"] ?? "",
            width: size("width"),
            height: size("height"),
            link: style.link
        )))
        isAfterImage = true
    }

    private static func attributes(in text: Substring) -> [String: String] {
        var attributes = [String: String]()
        var remaining = text
        func isSpace(_ character: Character) -> Bool {
            return character.isWhitespace || character == "/"
        }
        while true {
            remaining = remaining.drop(while: isSpace)
            let name = remaining.prefix { $0 != "=" && !$0.isWhitespace && $0 != "/" }
            if name.isEmpty {
                if remaining.isEmpty { return attributes }
                remaining = remaining.dropFirst()
                continue
            }
            remaining = remaining.dropFirst(name.count).drop { $0.isWhitespace }
            guard remaining.first == "=" else {
                attributes[name.lowercased()] = ""
                continue
            }
            remaining = remaining.dropFirst().drop { $0.isWhitespace }
            let value: Substring
            if let quote = remaining.first, quote == "\"" || quote == "'" {
                remaining = remaining.dropFirst()
                value = remaining.prefix { $0 != quote }
                remaining = remaining.dropFirst(value.count + 1)
            } else {
                value = remaining.prefix { !$0.isWhitespace }
                remaining = remaining.dropFirst(value.count)
            }
            // the first one counts, as in browsers
            if attributes[name.lowercased()] == nil {
                attributes[name.lowercased()] = decodingHTMLEntities(String(value))
            }
        }
    }

    private static func cssProperties(_ css: String) -> [(String, String)] {
        return css.split(separator: ";").compactMap { declaration in
            let parts = declaration.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return (parts[0].trimmingCharacters(in: .whitespaces).lowercased(),
                    parts[1].replacingOccurrences(of: "!important", with: "")
                        .trimmingCharacters(in: .whitespaces).lowercased())
        }
    }

    private static let colorNames = [
        "black": "#000000", "silver": "#C0C0C0", "gray": "#808080", "grey": "#808080",
        "white": "#FFFFFF", "maroon": "#800000", "red": "#FF0000", "purple": "#800080",
        "fuchsia": "#FF00FF", "green": "#008000", "lime": "#00FF00", "olive": "#808000",
        "yellow": "#FFFF00", "navy": "#000080", "blue": "#0000FF", "teal": "#008080",
        "aqua": "#00FFFF", "orange": "#FFA500", "darkred": "#8B0000", "darkgreen": "#006400",
        "darkblue": "#00008B", "brown": "#A52A2A",
    ]

    private static func color(_ value: String?) -> LayoutColor.RGB? {
        guard let value = value?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        if let hex = colorNames[value] {
            return LayoutColor.RGB(hex: hex)
        }
        guard value.hasPrefix("#") else { return nil }
        // "#F80" is short for "#FF8800"
        let hex = value.count == 4 ? value.dropFirst().map { "\($0)\($0)" }.joined() : value
        return LayoutColor.RGB(hex: hex)
    }
}

// MARK: Entities

/// Names of the characters from U+00A0 to U+00FF, in order
private let latin1Entities = """
nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr \
deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest \
Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml \
ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig \
agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml \
eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml
"""

private let entities: [String: String] = {
    var entities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "bull": "•", "hellip": "…", "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’",
        "sbquo": "‚", "ldquo": "“", "rdquo": "”", "bdquo": "„", "lsaquo": "‹", "rsaquo": "›",
        "trade": "™", "euro": "€", "dagger": "†", "Dagger": "‡", "permil": "‰", "prime": "′",
        "Prime": "″", "larr": "←", "uarr": "↑", "rarr": "→", "darr": "↓", "harr": "↔",
        "ensp": "\u{2002}", "emsp": "\u{2003}", "thinsp": "\u{2009}", "zwnj": "\u{200C}",
        "zwj": "\u{200D}", "OElig": "Œ", "oelig": "œ", "Scaron": "Š", "scaron": "š",
        "Yuml": "Ÿ", "fnof": "ƒ", "circ": "ˆ", "tilde": "˜", "minus": "−", "infin": "∞",
        "ne": "≠", "le": "≤", "ge": "≥", "asymp": "≈", "radic": "√", "check": "✓",
        "star": "☆", "starf": "★", "hearts": "♥", "Omega": "Ω", "alpha": "α", "beta": "β",
        "pi": "π", "mu": "μ",
    ]
    for (offset, name) in latin1Entities.split(separator: " ").enumerated() {
        entities[String(name)] = UnicodeScalar(UInt32(0xA0 + offset)).map { String(Character($0)) }
    }
    return entities
}()

/// Replaces entities such as "&amp;" and "&#8226;" with their characters
func decodingHTMLEntities(_ text: String) -> String {
    guard text.contains("&") else { return text }
    var result = ""
    var remaining = Substring(text)
    while let start = remaining.firstIndex(of: "&") {
        result += remaining[..<start]
        remaining = remaining[start...]
        let name = remaining.dropFirst().prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "#") }
        let hasEnd = remaining.dropFirst(name.count + 1).first == ";"
        if hasEnd, let character = character(forEntity: String(name)) {
            result += character
            remaining = remaining.dropFirst(name.count + 2)
        } else {
            result += "&"
            remaining = remaining.dropFirst()
        }
    }
    return result + remaining
}

private func character(forEntity name: String) -> String? {
    guard name.hasPrefix("#") else { return entities[name] }
    let digits = name.dropFirst()
    let number = digits.lowercased().hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
    guard let number, number > 0 else { return nil }
    return UnicodeScalar(number).map { String(Character($0)) }
}
