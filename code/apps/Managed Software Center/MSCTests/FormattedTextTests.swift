//
//  FormattedTextTests.swift
//  MSCTests
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Testing

/// Text of all runs, with a line for each image
private func text(_ html: String) -> String {
    return FormattedText(html: html).blocks.map {
        switch $0 {
        case let .text(runs): return runs.map { $0.text }.joined()
        case let .image(image): return "[\(image.source)]"
        }
    }.joined(separator: "\n")
}

private func runs(_ html: String) -> [FormattedText.Run] {
    return FormattedText(html: html).blocks.flatMap { block -> [FormattedText.Run] in
        if case let .text(runs) = block { return runs }
        return []
    }
}

struct FormattedTextTests {
    @Test(arguments: [
        ("", ""),
        ("Plain text", "Plain text"),
        ("One<br>two<br/>three<BR />four", "One\ntwo\nthree\nfour"),
        ("One<br><br>two", "One\n\ntwo"),
        ("One\n   two\t three", "One two three"),
        ("<br>  Text  <br><br>", "\nText"),
        ("<div>One</div><div>two</div>", "One\ntwo"),
        ("&nbsp;&nbsp;&bull; Item<br>", "\u{A0}\u{A0}• Item"),
        ("Fish &amp; chips &#8364;5 &#x20AC;6 &eacute;", "Fish & chips €5 €6 é"),
        ("&lt;b&gt; is a tag", "<b> is a tag"),
        ("AT&T &unknown; &", "AT&T &unknown; &"),
        ("1 < 2 and 3 > 2", "1 < 2 and 3 > 2"),
        ("One<!-- <b>hidden</b> -->two", "Onetwo"),
        ("<a title=\"a > b\" href=\"x\">link</a>", "link"),
        ("<unknown>kept</unknown>", "kept"),
        ("One<script>if (a < b) { c() }</script> two", "One two"),
        ("<STYLE>p { color: red }</Style><p>One</p>", "One"),
        ("One<script>never closed", "One"),
        ("<table><tr><th>A</th><td>1</td></tr><tr><th>B</th><td>2</td></tr></table>", "A 1\nB 2"),
        ("Not closed <b", "Not closed <b"),
        ("One<img src=\"a.png\">two", "One\n[a.png]\ntwo"),
        ("<img src=\"a.png\"><br>One", "[a.png]\nOne"),
        ("<img src=\"a.png\"><br><br>One", "[a.png]\n\nOne"),
    ])
    func textOfHTML(html: String, expected: String) {
        #expect(text(html) == expected)
    }

    @Test func nestedStyles() {
        let runs = runs("a<b>b<i>c</i></b><u>d</u>")
        #expect(runs.map { $0.text } == ["a", "b", "c", "d"])
        #expect(runs.map { $0.style.isBold } == [false, true, true, false])
        #expect(runs.map { $0.style.isItalic } == [false, false, true, false])
        #expect(runs.map { $0.style.isUnderlined } == [false, false, false, true])
    }

    /// Tags that are closed in the wrong order, or never, must not break the rest
    @Test func unbalancedTags() {
        let runs = runs("<b>a<i>b</b>c</i>d</p>")
        #expect(runs.map { $0.text } == ["a", "b", "cd"])
        #expect(runs.map { $0.style.isBold } == [true, true, false])
        #expect(runs.last?.style == FormattedText.Style())
    }

    @Test func linksAndColors() {
        let runs = runs("""
        <a href='https://example.com/?a=1&amp;b=2'>link</a>\
        <span class="warning">careful</span>\
        <span style="color: #F80; font-weight: bold">orange</span>\
        <font color="red">red</font>
        """)
        #expect(runs.map { $0.text } == ["link", "careful", "orange", "red"])
        #expect(runs[0].style.link == "https://example.com/?a=1&b=2")
        #expect(runs[1].style.isWarning)
        #expect(runs[2].style.color == LayoutColor.RGB(hex: "#FF8800"))
        #expect(runs[2].style.isBold)
        #expect(runs[3].style.color == LayoutColor.RGB(hex: "#FF0000"))
    }

    @Test func images() {
        let html = "<a href=\"https://example.com\"><img src=\"icons/a.png\" alt=\"An icon\" width=\"32px\"></a>"
        #expect(FormattedText(html: html).blocks == [
            .image(FormattedText.Image(source: "icons/a.png", label: "An icon",
                                       width: 32, height: nil, link: "https://example.com")),
        ])
        #expect(FormattedText(html: "<img alt=\"no source\">").blocks.isEmpty)
    }
}
