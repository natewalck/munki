//
//  NativeLayoutTests.swift
//  MSCTests
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Testing

private func item(status: String = "", _ values: [String: String] = [:]) -> LayoutItem {
    return LayoutItem(id: "Item", name: "Item", status: status, values: values)
}

private func block(_ source: [String: Any]) throws -> LayoutBlock {
    return try #require(LayoutBlock(source, id: 0, localize: { $0 }))
}

struct NativeLayoutTests {
    @Test func placeholders() {
        let text = LayoutText("${name} costs $5 ${missing}and ${not closed")
        #expect(text.placeholders == ["name", "missing"])
        #expect(text.resolved(with: ["name": "Item"]) == "Item costs $5 and ${not closed")
    }

    @Test func formattedTextAsksForHTML() throws {
        let block = try block(["type": "formatted_text", "text": "${description}", "url": "${link}"])
        #expect(block.placeholders == ["html:description", "link"])
        #expect(block.text.resolved(with: ["html:description": "<b>text</b>"]) == "<b>text</b>")
    }

    /// Layouts written for a newer version still load
    @Test func unknownBlocksAreSkipped() throws {
        let layout = try #require(NativeLayout(["blocks": [
            ["type": "hologram"],
            ["type": "button", "action": "self_destruct", "text": "Do it"],
            ["type": "text", "text": "${a}"],
        ]]))
        #expect(layout.blocks.map { $0.kind } == [.text])
        #expect(layout.placeholders == ["a"])
        #expect(NativeLayout(["blocks": [["type": "hologram"]]]) == nil)
        #expect(NativeLayout("text") == nil)
    }

    @Test func visibility() throws {
        let forStatus = try block(["type": "text", "show_for_status": ["installed", "removing"],
                                   "hide_for_status": ["removing"]])
        #expect(forStatus.isVisible(for: item(status: "installed")))
        #expect(!forStatus.isVisible(for: item(status: "removing")))
        #expect(!forStatus.isVisible(for: item(status: "unavailable")))

        let forValues = try block(["type": "text", "show_if": "a", "hide_if": "b"])
        #expect(forValues.placeholders == ["a", "b"])
        #expect(forValues.isVisible(for: item(["a": "0"])))
        #expect(forValues.isVisible(for: item(["a": "1", "b": ""])))
        #expect(!forValues.isVisible(for: item(["a": "1", "b": "1"])))
        #expect(!forValues.isVisible(for: item()))
    }

    @Test func disabledButtons() throws {
        let button = try block(["type": "button", "action": "item_action", "disable_if": "busy"])
        #expect(!button.isDisabled(for: item(status: "installed")))
        #expect(button.isDisabled(for: item(status: "installed", ["busy": "1"])))
        #expect(button.isDisabled(for: item(status: "installing")))
        // only the item action depends on the status
        let other = try block(["type": "button", "action": "download_anyway"])
        #expect(!other.isDisabled(for: item(status: "installing")))
    }

    @Test func largeBoldTextIsAHeading() throws {
        #expect(try block(["type": "text", "font_size": 20, "font_weight": "semibold"]).isHeading)
        #expect(try !block(["type": "text", "font_size": 20]).isHeading)
        #expect(try !block(["type": "text", "font_size": 12, "font_weight": "bold"]).isHeading)
        #expect(try !block(["type": "link", "font_size": 20, "font_weight": "bold"]).isHeading)
    }

    @Test func displayNameOfAnItem() {
        #expect(item(status: "installed", ["display_name": "Text Editor"]).displayName == "Text Editor")
        #expect(item(status: "installed").displayName == "Item")
        #expect(LayoutItem(id: "", name: "", status: "", values: ["display_name": "Page"]).displayName.isEmpty)
    }

    @Test(arguments: [(500.0, 2), (999.0, 2), (1000.0, 3), (1399.0, 3), (1400.0, 4)])
    func defaultColumns(width: Double, count: Int) {
        #expect(LayoutColumns([:]).count(forPageWidth: width) == count)
    }

    @Test func customColumns() {
        let fixed = LayoutColumns(["columns": 3])
        #expect(fixed.count(forPageWidth: 100) == 3)
        let wide = LayoutColumns(["column_breakpoints": [0, 0, 1280], "column_spacing": 40])
        #expect(wide.count(forPageWidth: 1279) == 2)
        #expect(wide.count(forPageWidth: 1280) == 3)
        #expect(wide.spacing == 40)
        #expect(LayoutColumns(["column_spacing": 1e300]).spacing == 0)
        #expect(LayoutColumns(["column_spacing": Double.nan]).spacing == 0)
        #expect(LayoutColumns(["column_spacing": -5]).spacing == 0)
        // never less than one
        #expect(LayoutColumns(["column_breakpoints": [600]]).count(forPageWidth: 500) == 1)
        #expect(LayoutColumns(["columns": 0]) == LayoutColumns([:]))
    }

    @Test func plainTextFromHTML() {
        #expect(plainText(fromHTML: "Restart &amp; <b>wait</b><br/>now") == "Restart & wait\nnow")
        #expect(plainText(fromHTML: "1 < 2") == "1 < 2")
    }
}
