//
//  NativeLayoutView.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import SwiftUI

// Draws the layouts described in NativeLayout.swift. Must run on macOS 12.

/// What a native page shows, and what happens when the user clicks something.
///
/// The page's values and each of its lists can be observed separately. That way progress,
/// which arrives several times a second, doesn't cause the lists to be drawn again.
final class NativePageModel: ObservableObject {
    struct Content {
        /// Page name used by the CustomPages preference, such as "myitems"
        let name: String
        /// What VoiceOver calls the page
        let title: String
        let showcase: NativeLayout?
        let layout: NativeLayout
        let footer: NativeLayout?
        /// Changes when the page is refreshed, so that updated icons are noticed
        let revision: Int

        var placeholders: Set<String> {
            return [showcase, layout, footer].reduce(into: Set<String>()) { names, layout in
                names.formUnion(layout?.placeholders ?? [])
            }
        }
    }

    /// Values that belong to the page and not to the items in its lists
    final class Page: ObservableObject {
        @Published var item: LayoutItem

        init(_ item: LayoutItem) {
            self.item = item
        }
    }

    final class ItemList: ObservableObject {
        @Published var items = [LayoutItem]()
    }

    @Published private(set) var content: Content
    /// False while another page is in front of this one
    @Published var isVisible = true
    let page: Page
    private(set) var lists = [String: ItemList]()

    let performAction: (LayoutBlock.Action, LayoutItem) -> Void
    let openLink: (String) -> Void

    init(content: Content,
         pageItem: LayoutItem,
         lists: [String: [LayoutItem]],
         performAction: @escaping (LayoutBlock.Action, LayoutItem) -> Void,
         openLink: @escaping (String) -> Void)
    {
        self.content = content
        page = Page(pageItem)
        self.performAction = performAction
        self.openLink = openLink
        for (name, items) in lists {
            list(named: name).items = items
        }
    }

    func list(named name: String) -> ItemList {
        if let list = lists[name] {
            return list
        }
        let list = ItemList()
        lists[name] = list
        return list
    }

    /// Replaces everything on the page
    func show(_ content: Content, pageItem: LayoutItem, lists newLists: [String: [LayoutItem]],
              animated: Bool)
    {
        withAnimation(animated ? .easeInOut(duration: 0.5) : nil) {
            self.content = content
            page.item = pageItem
            for name in Set(lists.keys).union(newLists.keys) {
                let list = self.list(named: name)
                let items = newLists[name] ?? []
                if list.items != items {
                    list.items = items
                }
            }
        }
    }

    /// Accessibility identifier for a part of the page, such as updates.update_all, or for
    /// a part of an item, such as myitems.action.Firefox. Rows can have buttons with the
    /// same label, so UI tests need these to tell them apart.
    func identifier(_ part: String, for item: LayoutItem) -> String {
        return item.id.isEmpty ? "\(content.name).\(part)" : "\(content.name).\(part).\(item.id)"
    }
}

/// What all blocks on a page need to know
struct LayoutContext: Equatable {
    let model: NativePageModel
    let pageWidth: Double
    let revision: Int

    static func == (lhs: LayoutContext, rhs: LayoutContext) -> Bool {
        return lhs.model === rhs.model && lhs.pageWidth == rhs.pageWidth
            && lhs.revision == rhs.revision
    }
}

struct NativePageView: View {
    @ObservedObject var model: NativePageModel

    var body: some View {
        GeometryReader { geometry in
            let context = LayoutContext(model: model,
                                        pageWidth: Double(geometry.size.width),
                                        revision: model.content.revision)
            ScrollView {
                VStack(spacing: 0) {
                    if let showcase = model.content.showcase {
                        TopLevelBlocksView(blocks: showcase.blocks, page: model.page, context: context)
                    }
                    TopLevelBlocksView(blocks: model.content.layout.blocks,
                                       page: model.page, context: context)
                    // keeps the footer at the bottom of the window on short pages
                    Spacer(minLength: model.content.footer == nil ? 0 : 20)
                    if let footer = model.content.footer {
                        TopLevelBlocksView(blocks: footer.blocks, alignment: .center,
                                           page: model.page, context: context)
                    }
                }
                .frame(minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
        }
        // tells VoiceOver users that they have left the sidebar, and where they are
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: model.content.title))
        // the banner reaches the top of the window, behind the toolbar
        .ignoresSafeArea(.container, edges: model.content.showcase == nil ? [] : .top)
        // links inside text
        .environment(\.openURL, OpenURLAction { [model] url in
            model.openLink(url.absoluteString)
            return .handled
        })
    }
}

/// The blocks of a page or footer. Keeps them away from the edges of the page, except for
/// those that are meant to reach them.
private struct TopLevelBlocksView: View {
    let blocks: [LayoutBlock]
    var alignment = Alignment.topLeading
    @ObservedObject var page: NativePageModel.Page
    let context: LayoutContext

    var body: some View {
        ForEach(blocks) { block in
            if block.isVisible(for: page.item) {
                if block.style.fullWidth {
                    LayoutBlockView(block: block, item: page.item, context: context)
                } else {
                    LayoutBlockView(block: block, item: page.item, context: context)
                        .frame(maxWidth: .infinity, alignment: alignment)
                        .insideMargins()
                }
            }
        }
    }
}

private extension View {
    func insideMargins() -> some View {
        return padding(.horizontal, 40)
            .frame(maxWidth: 1600)
            .frame(maxWidth: .infinity)
    }
}

struct LayoutBlocksView: View {
    let blocks: [LayoutBlock]
    let item: LayoutItem
    let context: LayoutContext

    var body: some View {
        ForEach(blocks) { block in
            if block.isVisible(for: item) {
                LayoutBlockView(block: block, item: item, context: context)
            }
        }
    }
}

private struct LayoutBlockView: View {
    let block: LayoutBlock
    let item: LayoutItem
    let context: LayoutContext

    private var style: LayoutStyle { return block.style }
    private var model: NativePageModel { return context.model }

    var body: some View {
        content
            .padding(.top, style.paddingTop)
            .padding(.bottom, style.paddingBottom)
    }

    @ViewBuilder
    private var content: some View {
        switch block.kind {
        case .text:
            styledText
                .selectable(style.selectable)
                .accessibilityIdentifier(textIdentifier)
                .accessibilityAddTraits(block.isHeading ? .isHeader : [])
                // some layouts use a space to keep other blocks in place
                .accessibilityHidden(isBlank(block.text))
        case .formattedText:
            FormattedTextView(block: block, item: item, revision: context.revision)
        case .linkList:
            LayoutLinkList(block: block, list: model.list(named: block.listName))
        case .image:
            LayoutImage(source: block.source.resolved(with: item.values),
                        width: style.width ?? style.height ?? 32,
                        height: style.height ?? style.width ?? 32,
                        revision: context.revision)
                .accessibilityLabel(block.label.resolved(with: item.values))
                // without a label, it's only decoration
                .accessibilityHidden(isBlank(block.label))
        case .slideshow:
            LayoutSlideshow(block: block, item: item, context: context)
        case .link:
            link
        case .button:
            button
        case .row:
            container {
                HStack(alignment: .top, spacing: style.spacing) {
                    children
                }
                .frame(width: optional(style.width), height: optional(style.height), alignment: .topLeading)
            }
        case .column:
            container {
                VStack(alignment: style.alignment.horizontal, spacing: style.spacing) {
                    children
                }
                .frame(width: optional(style.width), height: optional(style.height),
                       alignment: style.alignment.frame)
                .frame(maxWidth: style.width == nil && style.fillWidth ? .infinity : nil,
                       alignment: style.alignment.frame)
            }
        case .grid:
            container {
                LayoutGrid(block: block, pageWidth: context.pageWidth) {
                    children
                }
            }
        case .list:
            LayoutList(block: block, context: context, list: model.list(named: block.listName))
                .equatable()
        case .divider:
            Divider()
        case .spacer:
            Spacer(minLength: 0)
        case .spinner:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(block.label.resolved(with: item.values))
                // without a label, the text beside it tells what is going on
                .accessibilityHidden(isBlank(block.label))
        case .progress:
            progressBar
        case .info:
            LayoutInfoButton(block: block, item: item, revision: context.revision)
        }
    }

    private func isBlank(_ text: LayoutText) -> Bool {
        return text.resolved(with: item.values).allSatisfy { $0.isWhitespace }
    }

    private var children: some View {
        LayoutBlocksView(blocks: block.blocks, item: item, context: context)
    }

    /// Adds what rows, columns and grids have in common
    @ViewBuilder
    private func container<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if style.fullWidth {
            content()
                .frame(maxWidth: .infinity, alignment: style.alignment.frame)
                .insideMargins()
                .background(style.backgroundColor?.color ?? .clear)
        } else {
            content()
                .background(style.backgroundColor?.color ?? .clear)
        }
    }

    private var link: some View {
        Button {
            model.openLink(block.url.resolved(with: item.values))
        } label: {
            if block.blocks.isEmpty {
                styledText
            } else {
                children
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(linkLabel)
        .accessibilityAddTraits(.isLink)
        .accessibilityRemoveTraits(.isButton)
    }

    private var linkLabel: String {
        let label = block.label.resolved(with: item.values)
        return label.isEmpty ? block.text.resolved(with: item.values) : label
    }

    private var button: some View {
        Button(block.text.resolved(with: item.values)) {
            if let action = block.action {
                // Not inside the button's own action: SwiftUI holds back other buttons until that
                // returns, and the action may run a modal session with buttons of its own.
                RunLoop.main.perform {
                    MainActor.assumeIsolated { model.performAction(action, item) }
                }
            }
        }
        .buttonStyle(PillButtonStyle(style: style))
        .disabled(block.isDisabled(for: item))
        .accessibilityIdentifier(buttonIdentifier)
        // other rows have buttons with the same label
        .accessibilityHint(item.displayName)
    }

    private var buttonIdentifier: String {
        guard let action = block.action else { return "" }
        return model.identifier(action == .itemAction ? "action" : action.rawValue, for: item)
    }

    private var textIdentifier: String {
        let showsStatus = block.text.placeholders.contains("status_text") && !item.id.isEmpty
        return showsStatus ? model.identifier("status", for: item) : ""
    }

    private var styledText: some View {
        Text(verbatim: block.text.resolved(with: item.values))
            .font(.system(size: style.fontSize ?? 13, weight: style.fontWeight?.font ?? .regular))
            .foregroundColor(style.color?.color ?? .primary)
            .textCase(style.uppercase ? .uppercase : nil)
            .multilineTextAlignment(style.alignment.text)
            .lineLimit(style.lineLimit)
            .truncationMode(.tail)
    }

    @ViewBuilder
    private var progressBar: some View {
        Group {
            // anything but a positive number means that we don't know how long it will take
            if let value = Double(block.value.resolved(with: item.values)), value >= 0 {
                ProgressView(value: min(value, 100), total: 100)
            } else {
                ProgressView()
            }
        }
        .progressViewStyle(.linear)
        .frame(width: optional(style.width))
        .accessibilityLabel(block.label.resolved(with: item.values))
    }

    private func optional(_ value: Double?) -> CGFloat? {
        return value.map { CGFloat($0) }
    }
}

extension View {
    @ViewBuilder
    func selectable(_ isSelectable: Bool) -> some View {
        if isSelectable {
            textSelection(.enabled)
        } else {
            self
        }
    }
}

// MARK: Lists and grids

private struct LayoutGrid<Content: View>: View {
    let block: LayoutBlock
    let pageWidth: Double
    @ViewBuilder let content: Content

    var body: some View {
        let column = GridItem(.flexible(), spacing: CGFloat(block.columns.spacing), alignment: .topLeading)
        // lazy, so only the items that can be seen are drawn and have icons in memory
        LazyVGrid(columns: Array(repeating: column, count: block.columns.count(forPageWidth: pageWidth)),
                  alignment: .leading,
                  spacing: block.style.spacing) {
            content
        }
    }
}

private struct LayoutList: View, Equatable {
    let block: LayoutBlock
    let context: LayoutContext
    @ObservedObject var list: NativePageModel.ItemList

    /// Changes to the list's items cause it to be drawn again in any case
    static func == (lhs: LayoutList, rhs: LayoutList) -> Bool {
        return lhs.list === rhs.list && lhs.context == rhs.context && lhs.block == rhs.block
    }

    private var columnCount: Int {
        return block.columns.count(forPageWidth: context.pageWidth)
    }

    private var items: ArraySlice<LayoutItem> {
        guard let maxRows = block.maxRows else { return list.items[...] }
        return list.items.prefix(maxRows * columnCount)
    }

    var body: some View {
        if list.items.isEmpty {
            EmptyListView(blocks: block.emptyBlocks, page: context.model.page, context: context)
        } else {
            let firstRow = Set(block.rowDividers ? items.prefix(columnCount).map { $0.id } : [])
            LayoutGrid(block: block, pageWidth: context.pageWidth) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 0) {
                        if block.rowDividers, !firstRow.contains(item.id) {
                            Divider()
                        }
                        LayoutBlocksView(blocks: block.blocks, item: item, context: context)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(item.displayName)
                    .accessibilityIdentifier(context.model.identifier("row", for: item))
                }
            }
        }
    }
}

private struct EmptyListView: View {
    let blocks: [LayoutBlock]
    @ObservedObject var page: NativePageModel.Page
    let context: LayoutContext

    var body: some View {
        VStack(spacing: 0) {
            LayoutBlocksView(blocks: blocks, item: page.item, context: context)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: Buttons

private struct PillButtonStyle: ButtonStyle {
    let style: LayoutStyle

    func makeBody(configuration: Configuration) -> some View {
        return PillButton(style: style, configuration: configuration)
    }
}

private struct PillButton: View {
    let style: LayoutStyle
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    // same colors as the HTML pages
    private static let defaultTextColor = LayoutColor("#077BFF")?.color ?? .accentColor
    private static let defaultBackground = LayoutColor("#EEEEF6")?.color ?? .clear

    var body: some View {
        configuration.label
            .font(.system(size: style.fontSize ?? 10, weight: style.fontWeight?.font ?? .bold))
            .textCase(style.uppercase ? .uppercase : nil)
            .lineLimit(1)
            .foregroundColor(isEnabled ? style.color?.color ?? PillButton.defaultTextColor : .secondary)
            .padding(.horizontal, 10)
            .frame(minWidth: style.minWidth.map { CGFloat($0) })
            .frame(height: CGFloat(style.height ?? 24))
            .background(
                Capsule().fill(isEnabled ? style.backgroundColor?.color ?? PillButton.defaultBackground : .clear)
            )
            .overlay(
                Capsule().strokeBorder(Color.secondary.opacity(isEnabled ? 0 : 0.5), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

// MARK: Converting layout values to SwiftUI

extension LayoutColor {
    var color: Color {
        switch value {
        case .named(.primary): return .primary
        case .named(.secondary): return .secondary
        case .named(.accent): return .accentColor
        case .named(.warning): return LayoutColor.warningColor
        case let .custom(light, dark): return LayoutColor.dynamicColor(light: light, dark: dark)
        }
    }

    private static let warningColor: Color = {
        guard let light = RGB(hex: "#CC0000"), let dark = RGB(hex: "#FF3333") else { return .red }
        return dynamicColor(light: light, dark: dark)
    }()

    private static func dynamicColor(light: RGB, dark: RGB) -> Color {
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let rgb = isDark ? dark : light
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
    }
}

extension LayoutStyle.Weight {
    var font: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

extension LayoutStyle.Alignment {
    var horizontal: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var text: TextAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var frame: Alignment {
        switch self {
        case .leading: return .topLeading
        case .center: return .top
        case .trailing: return .topTrailing
        }
    }
}
