//
//  FormattedTextView.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import SwiftUI

/// Text that was written as HTML. If it has more lines than its block allows, a link opens
/// a sheet with all of it.
struct FormattedTextView: View {
    let block: LayoutBlock
    let item: LayoutItem
    let revision: Int
    @State private var isShowingAll = false
    @State private var limitedHeight = CGFloat(0)
    @State private var fullHeight = CGFloat(0)

    var body: some View {
        let text = FormattedText(html: block.text.resolved(with: item.values))
        if text.blocks.isEmpty {
            EmptyView()
        } else if let lineLimit = block.style.lineLimit {
            HStack(alignment: .bottom, spacing: 10) {
                FormattedBlocks(text: text, style: block.style, lineLimit: lineLimit, revision: revision)
                    .onHeightChange { limitedHeight = $0 }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(alignment: .topLeading) {
                        // not visible, but tells us if something was cut off
                        FormattedBlocks(text: text, style: block.style, lineLimit: nil, revision: revision)
                            .fixedSize(horizontal: false, vertical: true)
                            .onHeightChange { fullHeight = $0 }
                            .hidden()
                    }
                if fullHeight > limitedHeight + 1, !block.moreLabel.isEmpty {
                    Button(block.moreLabel.resolved(with: item.values)) {
                        isShowingAll = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: block.style.fontSize ?? 13))
                    .foregroundColor(.accentColor)
                    .fixedSize()
                }
            }
            .sheet(isPresented: $isShowingAll) {
                TextSheet(text: text, moreText: block.moreText.resolved(with: item.values),
                          style: block.style, revision: revision)
            }
        } else {
            FormattedBlocks(text: text, style: block.style, lineLimit: nil, revision: revision)
        }
    }
}

/// An icon that opens a sheet with an explanation
struct LayoutInfoButton: View {
    let block: LayoutBlock
    let item: LayoutItem
    let revision: Int
    @State private var isShowingText = false

    var body: some View {
        let text = block.text.resolved(with: item.values)
        let label = block.label.resolved(with: item.values)
        Button {
            isShowingText = true
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: block.style.fontSize ?? 13))
                .foregroundColor(block.style.color?.color ?? .secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label.isEmpty ? text : label)
        .sheet(isPresented: $isShowingText) {
            TextSheet(text: FormattedText(html: escapeHTML(text)),
                      moreText: block.moreText.resolved(with: item.values),
                      // the block's style is for the icon
                      style: LayoutStyle(["font_size": 14]), revision: revision)
        }
    }
}

private struct TextSheet: View {
    let text: FormattedText
    let moreText: String
    let style: LayoutStyle
    let revision: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .trailing, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    FormattedBlocks(text: text, style: style, lineLimit: nil, revision: revision)
                    if !moreText.isEmpty {
                        Text(verbatim: moreText)
                            .font(.system(size: style.fontSize ?? 13))
                            .foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .textSelection(.enabled)
            }
            Button(MSCLocalizedString("OK", comment: "OK button title")) {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(20)
        .frame(width: 480)
        .frame(minHeight: 160, maxHeight: 420)
    }
}

private struct FormattedBlocks: View {
    let text: FormattedText
    let style: LayoutStyle
    let lineLimit: Int?
    let revision: Int
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: style.alignment.horizontal, spacing: 8) {
            ForEach(Array(text.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case let .text(runs):
                    Text(attributedString(for: runs))
                        .foregroundColor(style.color?.color ?? .primary)
                        // for links on macOS 12
                        .tint(FormattedBlocks.linkColor)
                        .multilineTextAlignment(style.alignment.text)
                        .lineLimit(lineLimit)
                        .selectable(style.selectable)
                case let .image(image):
                    if let url = image.link.flatMap({ URL(string: $0) }) {
                        Button {
                            openURL(url)
                        } label: {
                            InlineImage(image: image, revision: revision)
                        }
                        .buttonStyle(.plain)
                    } else {
                        InlineImage(image: image, revision: revision)
                    }
                }
            }
        }
    }

    // same colors as the HTML pages
    private static let linkColor = LayoutColor(["light": "#3E6397", "dark": "#90B0EA"])?.color ?? .accentColor
    private static let warningColor = LayoutColor("warning")?.color ?? .red

    private func attributedString(for runs: [FormattedText.Run]) -> AttributedString {
        return runs.reduce(into: AttributedString()) { result, run in
            var part = AttributedString(run.text)
            var font = Font.system(size: style.fontSize ?? 13,
                                   weight: run.style.isBold ? .bold : style.fontWeight?.font ?? .regular,
                                   design: run.style.isMonospaced ? .monospaced : .default)
            if run.style.isItalic {
                font = font.italic()
            }
            part.font = font
            if run.style.isUnderlined {
                part.underlineStyle = Text.LineStyle.single
            }
            if run.style.isStruckThrough {
                part.strikethroughStyle = Text.LineStyle.single
            }
            if run.style.isWarning {
                part.foregroundColor = FormattedBlocks.warningColor
            } else if let color = run.style.color {
                part.foregroundColor = LayoutColor(rgb: color).color
            }
            if let url = run.style.link.flatMap({ URL(string: $0) }) {
                part.link = url
                part.foregroundColor = FormattedBlocks.linkColor
            }
            result.append(part)
        }
    }
}

/// Links that follow each other like words, on as many lines as needed
struct LayoutLinkList: View {
    let block: LayoutBlock
    @ObservedObject var list: NativePageModel.ItemList

    var body: some View {
        Text(links)
            .font(.system(size: block.style.fontSize ?? 13,
                          weight: block.style.fontWeight?.font ?? .regular))
            .foregroundColor(block.style.color?.color ?? .primary)
            // macOS 12 draws links in this color and ignores the color of the text
            .tint(block.style.color?.color ?? .primary)
            .multilineTextAlignment(block.style.alignment.text)
            .lineSpacing(CGFloat(block.style.spacing))
            .frame(maxWidth: .infinity, alignment: block.style.alignment.frame)
    }

    private var links: AttributedString {
        var result = AttributedString()
        for (index, item) in list.items.enumerated() {
            if index > 0 {
                result.append(AttributedString(block.separator))
            }
            // keeps each link on one line
            let text = block.text.resolved(with: item.values)
                .replacingOccurrences(of: " ", with: "\u{A0}")
            var link = AttributedString(text)
            link.link = URL(string: block.url.resolved(with: item.values))
            link.foregroundColor = block.style.color?.color ?? .primary
            result.append(link)
        }
        return result
    }
}

private extension View {
    func onHeightChange(_ action: @escaping (CGFloat) -> Void) -> some View {
        return background(GeometryReader { geometry in
            Color.clear
                .onAppear { action(geometry.size.height) }
                .onChange(of: geometry.size.height) { action($0) }
        })
    }
}
