//
//  NativeLayoutView.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import ImageIO
import SwiftUI

// Draws the layouts described in NativeLayout.swift. Must run on macOS 12.

/// What a native page shows, and what happens when the user clicks something
final class NativePageModel: ObservableObject {
    struct Content {
        /// Page name used by the CustomPages preference, such as "myitems"
        let name: String
        let layout: NativeLayout
        let footer: NativeLayout
        /// Values that belong to the page and not to one of its items
        let page: LayoutItem
        /// Changes when the page is refreshed, so that updated icons are noticed
        let revision: Int
    }

    @Published var content: Content
    @Published var items: [LayoutItem]

    let performAction: (LayoutBlock.Action, LayoutItem) -> Void
    let openLink: (String) -> Void

    init(content: Content,
         items: [LayoutItem],
         performAction: @escaping (LayoutBlock.Action, LayoutItem) -> Void,
         openLink: @escaping (String) -> Void)
    {
        self.content = content
        self.items = items
        self.performAction = performAction
        self.openLink = openLink
    }

    /// Accessibility identifier for a part of an item, such as myitems.action.Firefox.
    /// Rows can have buttons with the same label, so UI tests need these to tell them apart.
    func identifier(_ part: String, for item: LayoutItem) -> String {
        return item.id.isEmpty ? "" : "\(content.name).\(part).\(item.id)"
    }

    /// Replaces one item, leaving the others alone
    func update(_ item: LayoutItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }), items[index] != item {
            items[index] = item
        }
    }
}

struct NativePageView: View {
    @ObservedObject var model: NativePageModel

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LayoutBlocksView(blocks: model.content.layout.blocks,
                                     item: model.content.page,
                                     model: model,
                                     pageWidth: geometry.size.width)
                    // keeps the footer at the bottom of the window on short pages
                    Spacer(minLength: 20)
                    VStack(spacing: 0) {
                        LayoutBlocksView(blocks: model.content.footer.blocks,
                                         item: model.content.page,
                                         model: model,
                                         pageWidth: geometry.size.width)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 40)
                .frame(maxWidth: 1600, minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct LayoutBlocksView: View {
    let blocks: [LayoutBlock]
    let item: LayoutItem
    let model: NativePageModel
    let pageWidth: CGFloat

    var body: some View {
        ForEach(blocks) { block in
            if block.isVisible(forStatus: item.status) {
                LayoutBlockView(block: block, item: item, model: model, pageWidth: pageWidth)
            }
        }
    }
}

private struct LayoutBlockView: View {
    let block: LayoutBlock
    let item: LayoutItem
    let model: NativePageModel
    let pageWidth: CGFloat

    private var style: LayoutStyle { return block.style }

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
                .accessibilityIdentifier(
                    block.text.placeholders.contains("status_text") ? model.identifier("status", for: item) : "")
        case .image:
            LayoutImage(source: block.source.resolved(with: item.values),
                        width: style.width ?? style.height ?? 32,
                        height: style.height ?? style.width ?? 32,
                        revision: model.content.revision)
                .accessibilityLabel(block.label.resolved(with: item.values))
        case .link:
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
        case .button:
            Button(block.text.resolved(with: item.values)) {
                if let action = block.action {
                    model.performAction(action, item)
                }
            }
            .buttonStyle(PillButtonStyle(style: style))
            .disabled(LayoutBlockView.inactiveStatuses.contains(item.status))
            .accessibilityIdentifier(model.identifier("action", for: item))
        case .row:
            HStack(alignment: .top, spacing: style.spacing) {
                children
            }
            .frame(width: optional(style.width), height: optional(style.height), alignment: .topLeading)
        case .column:
            VStack(alignment: style.alignment.horizontal, spacing: style.spacing) {
                children
            }
            .frame(width: optional(style.width), height: optional(style.height),
                   alignment: style.alignment.frame)
            .frame(maxWidth: style.width == nil ? .infinity : nil,
                   alignment: style.alignment.frame)
        case .list:
            LayoutList(block: block, page: item, model: model, pageWidth: pageWidth)
        case .divider:
            Divider()
        case .spinner:
            ProgressView()
                .controlSize(.small)
        }
    }

    /// Statuses for which the action button only shows information
    private static let inactiveStatuses: Set<String> = [
        "installed-not-removable", "unavailable", "installing",
        "must-be-installed", "update-must-be-installed", "removing",
    ]

    private var children: some View {
        LayoutBlocksView(blocks: block.blocks, item: item, model: model, pageWidth: pageWidth)
    }

    private var linkLabel: String {
        let label = block.label.resolved(with: item.values)
        return label.isEmpty ? block.text.resolved(with: item.values) : label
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

    private func optional(_ value: Double?) -> CGFloat? {
        return value.map { CGFloat($0) }
    }
}

private struct LayoutList: View {
    let block: LayoutBlock
    let page: LayoutItem
    @ObservedObject var model: NativePageModel
    let pageWidth: CGFloat

    /// Same breakpoints as the HTML pages
    private var columnCount: Int {
        if let columns = block.columns {
            return columns
        }
        if pageWidth >= 1400 {
            return 4
        }
        return pageWidth >= 1000 ? 3 : 2
    }

    var body: some View {
        if model.items.isEmpty {
            VStack(spacing: 0) {
                LayoutBlocksView(blocks: block.emptyBlocks, item: page, model: model, pageWidth: pageWidth)
            }
            .frame(maxWidth: .infinity)
        } else {
            // lazy, so only the items that can be seen are drawn and have icons in memory
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 0, alignment: .topLeading),
                               count: columnCount),
                alignment: .leading,
                spacing: block.style.spacing
            ) {
                ForEach(model.items) { item in
                    VStack(alignment: .leading, spacing: 0) {
                        LayoutBlocksView(blocks: block.blocks, item: item, model: model, pageWidth: pageWidth)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(model.identifier("row", for: item))
                }
            }
        }
    }
}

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

// MARK: Images

private struct LayoutImage: View {
    let source: String
    let width: Double
    let height: Double
    let revision: Int
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.clear
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: CGFloat(width), height: CGFloat(height))
        .task(id: "\(revision)|\(source)") {
            image = await LayoutImageCache.shared.image(atPath: path, maxDimension: max(width, height))
        }
    }

    /// Images are found in our html directory, as they are for the HTML pages. It
    /// holds Munki's icons and any custom resources. Paths that lead out of it are refused.
    private var path: String {
        let relativePath = unquote(source)
        if relativePath.isEmpty || relativePath.hasPrefix("/")
            || relativePath.split(separator: "/").contains("..")
        {
            return ""
        }
        return NSString.path(withComponents: [html_dir(), relativePath])
    }
}

/// Icons are often 512 or 1024 pixels wide. This keeps copies at the size we draw
/// them, and reads them away from the main thread.
private final class LayoutImageCache {
    static let shared = LayoutImageCache()

    /// NSImage is only marked as Sendable since macOS 14. Ours never change once loaded.
    private struct LoadedImage: @unchecked Sendable {
        let image: NSImage
    }

    // NSCache is safe to use from any thread
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 200
    }

    func image(atPath path: String, maxDimension: Double) async -> NSImage? {
        if path.isEmpty {
            return nil
        }
        let cache = self.cache
        return await Task.detached(priority: .userInitiated) { () -> LoadedImage? in
            // resolve symlinks, since the date of a link itself doesn't change
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let key = "\(url.path)|\(modified)|\(maxDimension)" as NSString
            if let image = cache.object(forKey: key) {
                return LoadedImage(image: image)
            }
            guard let image = LayoutImageCache.loadImage(at: url, maxDimension: maxDimension) else {
                return nil
            }
            cache.setObject(image, forKey: key)
            return LoadedImage(image: image)
        }.value?.image
    }

    private static func loadImage(at url: URL, maxDimension: Double) -> NSImage? {
        // twice the size in points, for Retina displays
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension * 2),
        ] as [CFString: Any] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else {
            // formats that ImageIO can't read, such as SVG
            return NSImage(contentsOf: url)
        }
        return NSImage(cgImage: thumbnail, size: .zero)
    }
}

// MARK: Converting layout values to SwiftUI

private extension LayoutColor {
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

private extension LayoutStyle.Weight {
    var font: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

private extension LayoutStyle.Alignment {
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
