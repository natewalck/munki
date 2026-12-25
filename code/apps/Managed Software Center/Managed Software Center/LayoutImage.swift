//
//  LayoutImage.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import ImageIO
import SwiftUI

/// An image that is scaled to fit
struct LayoutImage: View {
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
            image = await LayoutImageCache.shared.image(from: source, maxDimension: max(width, height))
        }
    }
}

/// An image inside formatted text. Has its own size, unless the text says otherwise,
/// but is never wider than the text.
struct InlineImage: View {
    let image: FormattedText.Image
    let revision: Int
    @State private var loadedImage: NSImage?

    /// Larger images are scaled down, to save memory
    private static let maxDimension = 1600.0

    var body: some View {
        ZStack {
            if let loadedImage {
                let size = displaySize(of: loadedImage)
                Image(nsImage: loadedImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(size, contentMode: .fit)
                    .frame(maxWidth: size.width, maxHeight: size.height, alignment: .leading)
                    .accessibilityLabel(image.label)
            }
        }
        .task(id: "\(revision)|\(image.source)") {
            loadedImage = await LayoutImageCache.shared.image(
                from: image.source, maxDimension: InlineImage.maxDimension)
        }
    }

    private func displaySize(of loadedImage: NSImage) -> CGSize {
        let size = loadedImage.size
        guard size.width > 0, size.height > 0 else { return CGSize(width: 1, height: 1) }
        let ratio = size.width / size.height
        switch (image.width.map { CGFloat($0) }, image.height.map { CGFloat($0) }) {
        case let (width?, height?): return CGSize(width: width, height: height)
        case let (width?, nil): return CGSize(width: width, height: width / ratio)
        case let (nil, height?): return CGSize(width: height * ratio, height: height)
        case (nil, nil): return size
        }
    }
}

/// Images that take turns, such as the banner on the Software page
struct LayoutSlideshow: View {
    let block: LayoutBlock
    let item: LayoutItem
    let context: LayoutContext
    @ObservedObject private var model: NativePageModel
    @State private var images = [Slide]()
    @State private var current = 0

    private struct Slide: Identifiable {
        let id: Int
        let image: NSImage
        let url: String
        let label: String
    }

    init(block: LayoutBlock, item: LayoutItem, context: LayoutContext) {
        self.block = block
        self.item = item
        self.context = context
        model = context.model
    }

    private var height: Double { return block.style.height ?? 200 }

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: CGFloat(height))
            .overlay(alignment: .leading) {
                ZStack(alignment: .leading) {
                    ForEach(images) { slide in
                        Image(nsImage: slide.image)
                            .resizable()
                            .scaledToFill()
                            .opacity(slide.id == current ? 1 : 0)
                    }
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { openCurrentSlide() }
            .accessibilityRepresentation { accessibleSlide }
            .task(id: context.revision) { await loadImages() }
            // stops while another page is in front, and starts again when we're back
            .task(id: "\(model.isVisible)|\(images.count)") { await showSlides() }
    }

    private var currentSlide: Slide? {
        return images.first { $0.id == current }
    }

    /// Slides with no link and no label are only decoration
    @ViewBuilder
    private var accessibleSlide: some View {
        if let slide = currentSlide, !slide.url.isEmpty {
            Button(slide.label.isEmpty ? slide.url : slide.label) { openCurrentSlide() }
                .accessibilityAddTraits(.isLink)
                .accessibilityRemoveTraits(.isButton)
        } else if let slide = currentSlide, !slide.label.isEmpty {
            Image(nsImage: slide.image)
                .accessibilityLabel(slide.label)
        }
    }

    private func openCurrentSlide() {
        if let url = currentSlide?.url, !url.isEmpty {
            model.openLink(url)
        }
    }

    private func loadImages() async {
        var loadedImages = [Slide]()
        for slide in block.slides {
            // banners are much wider than they are tall
            let image = await LayoutImageCache.shared.image(
                from: slide.source.resolved(with: item.values), maxDimension: height * 8)
            if let image {
                loadedImages.append(Slide(id: loadedImages.count, image: image,
                                          url: slide.url.resolved(with: item.values),
                                          label: slide.label.resolved(with: item.values)))
            }
        }
        if Task.isCancelled { return }
        images = loadedImages
        if current >= images.count {
            current = 0
        }
    }

    private func showSlides() async {
        guard model.isVisible, images.count > 1 else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(min(block.interval, 86400) * 1_000_000_000))
            if Task.isCancelled { return }
            withAnimation(.easeInOut(duration: 1)) {
                current = (current + 1) % max(images.count, 1)
            }
        }
    }
}

/// Icons are often 512 or 1024 pixels wide. This keeps copies at the size we draw
/// them, and reads them away from the main thread.
final class LayoutImageCache {
    static let shared = LayoutImageCache()

    /// NSImage is only marked as Sendable since macOS 14. Ours never change once loaded.
    private nonisolated struct LoadedImage: @unchecked Sendable {
        let image: NSImage
    }

    // (unsafe) because NSCache isn't marked Sendable, though any thread can use it
    private nonisolated(unsafe) let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 200
    }

    /// - Parameters:
    ///   - source: A path in our html directory, as in HTML pages, or the address of an
    ///     image on a web server
    ///   - maxDimension: The largest width or height at which it will be drawn, in points
    func image(from source: String, maxDimension: Double) async -> NSImage? {
        let scheme = URL(string: source)?.scheme?.lowercased() ?? ""
        if ["http", "https", "data"].contains(scheme), let url = URL(string: source) {
            return await remoteImage(at: url, maxDimension: maxDimension)
        }
        return await localImage(atPath: LayoutImageCache.path(forSource: source), maxDimension: maxDimension)
    }

    /// Our html directory holds Munki's icons and any custom resources. Paths that lead
    /// out of it are refused.
    private static func path(forSource source: String) -> String {
        let relativePath = unquote(source)
        if relativePath.isEmpty || relativePath.hasPrefix("/")
            || relativePath.split(separator: "/").contains("..")
        {
            return ""
        }
        return NSString.path(withComponents: [html_dir(), relativePath])
    }

    private func localImage(atPath path: String, maxDimension: Double) async -> NSImage? {
        if path.isEmpty {
            return nil
        }
        nonisolated(unsafe) let cache = self.cache
        return await Task.detached(priority: .userInitiated) { () -> LoadedImage? in
            // resolve symlinks, since the date of a link itself doesn't change
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let key = "\(url.path)|\(modified)|\(maxDimension)" as NSString
            if let image = cache.object(forKey: key) {
                return LoadedImage(image: image)
            }
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)
            // ImageIO can't read all formats. SVG is an example.
            guard let image = LayoutImageCache.scaledImage(from: source, maxDimension: maxDimension)
                ?? NSImage(contentsOf: url)
            else { return nil }
            cache.setObject(image, forKey: key)
            return LoadedImage(image: image)
        }.value?.image
    }

    private func remoteImage(at url: URL, maxDimension: Double) async -> NSImage? {
        let key = "\(url.absoluteString)|\(maxDimension)" as NSString
        if let image = cache.object(forKey: key) {
            return image
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else {
            msc_debug_log("Could not load an image from \(url.scheme ?? "")://\(url.host ?? "")")
            return nil
        }
        let loadedImage = await Task.detached(priority: .userInitiated) { () -> LoadedImage? in
            let source = CGImageSourceCreateWithData(data as CFData, nil)
            return (LayoutImageCache.scaledImage(from: source, maxDimension: maxDimension)
                ?? NSImage(data: data)).map { LoadedImage(image: $0) }
        }.value
        if let image = loadedImage?.image {
            cache.setObject(image, forKey: key)
        }
        return loadedImage?.image
    }

    /// Returns a copy with no more pixels than needed. Its size in points is the size in
    /// pixels of the original, as in HTML pages, unless that is larger than maxDimension.
    private nonisolated static func scaledImage(from source: CGImageSource?, maxDimension: Double) -> NSImage? {
        // twice the size in points, for Retina displays
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension * 2),
        ] as [CFString: Any] as CFDictionary
        guard let source,
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else { return nil }
        let largestSide = Double(max(thumbnail.width, thumbnail.height))
        let scale = largestSide > maxDimension ? maxDimension / largestSide : 1
        return NSImage(cgImage: thumbnail, size: NSSize(width: Double(thumbnail.width) * scale,
                                                        height: Double(thumbnail.height) * scale))
    }
}
