//
//  Sidebar.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import AppKit
import SwiftUI

struct SidebarItem {
    let title: String
    let icon: String
    let page: String

    var localizedTitle: String {
        return title.localized(withComment: "\(title) label")
    }

    var isUpdates: Bool {
        return munkiURL(from: page) == MunkiURL.updates.rawValue
    }
}

final class SidebarModel: ObservableObject {
    let items: [SidebarItem]
    /// What VoiceOver calls the list
    let label: String
    @Published var selection: Int?
    @Published var updateCount = 0
    /// True while Munki checks for updates or installs them
    @Published var isUpdating = false

    /// Called when the user picks an item, also if it is the selected one
    private let open: (Int) -> Void

    init(items: [SidebarItem], label: String, open: @escaping (Int) -> Void) {
        self.items = items
        self.label = label
        self.open = open
    }

    func openItem(at index: Int) {
        guard items.indices.contains(index) else { return }
        selection = index
        open(index)
    }

    /// Opens the item above or below the selected one
    func moveSelection(by offset: Int) {
        guard let selection else {
            openItem(at: offset > 0 ? 0 : items.count - 1)
            return
        }
        openItem(at: selection + offset)
    }
}

/// The search field with the list of pages below it
final class SidebarViewController: NSViewController {
    let model: SidebarModel
    let searchField: NSSearchField = SidebarSearchField()
    let list: NSView

    init(model: SidebarModel) {
        self.model = model
        list = SidebarHostingView(model: model)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 239, height: 269))
        searchField.controlSize = .large
        searchField.focusRingType = .none
        searchField.setAccessibilityIdentifier("sidebar.search")
        // the split view decides how wide the sidebar is
        for orientation in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            list.setContentHuggingPriority(.init(1), for: orientation)
            list.setContentCompressionResistancePriority(.init(1), for: orientation)
        }
        for subview in [searchField, list] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: view.topAnchor, constant: 45),
            searchField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 9),
            searchField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -9),
            searchField.heightAnchor.constraint(equalToConstant: 30),
            list.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 22),
            list.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        searchField.nextKeyView = list
    }
}

private final class SidebarSearchField: NSSearchField {
    /// Shift-Tab goes to the page, or to its last button. SwiftUI doesn't link the views it
    /// adds for buttons back to the page, so without buttons that can have focus there would
    /// be no previous view.
    override var previousValidKeyView: NSView? {
        return super.previousValidKeyView ?? window?.initialFirstResponder
    }
}

/// Has keyboard focus as a whole, like a list in AppKit. The arrow keys move the selection.
private final class SidebarHostingView: NSHostingView<SidebarList> {
    private let model: SidebarModel

    init(model: SidebarModel) {
        self.model = model
        super.init(rootView: SidebarList(model: model))
    }

    @available(*, unavailable)
    required init(rootView _: SidebarList) {
        fatalError("init(rootView:) has not been implemented")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { return true }
    override var canBecomeKeyView: Bool { return !isHiddenOrHasHiddenAncestor }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .upArrow?: model.moveSelection(by: -1)
        case .downArrow?: model.moveSelection(by: 1)
        default: super.keyDown(with: event)
        }
    }
}

private struct SidebarList: View {
    @ObservedObject var model: SidebarModel

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ForEach(model.items.indices, id: \.self) { index in
                    row(index)
                }
            }
            .padding(.horizontal, 10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: model.label))
    }

    private func row(_ index: Int) -> some View {
        let item = model.items[index]
        let isSelected = model.selection == index
        return SidebarRow(
            item: item,
            isSelected: isSelected,
            updateCount: item.isUpdates ? model.updateCount : 0,
            isUpdating: item.isUpdates && model.isUpdating
        )
        .contentShape(Rectangle())
        .onTapGesture { model.openItem(at: index) }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: item.localizedTitle))
        .accessibilityValue(Text(verbatim: item.isUpdates && model.updateCount > 0 ? String(model.updateCount) : ""))
        .accessibilityIdentifier("sidebar.item.\(item.title)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.openItem(at: index) }
    }
}

private struct SidebarRow: View {
    let item: SidebarItem
    let isSelected: Bool
    let updateCount: Int
    let isUpdating: Bool

    var body: some View {
        HStack(spacing: 3) {
            icon
                .frame(width: 30, height: 19)
                .offset(y: -1)
                .foregroundColor(Color(isSelected ? NSColor.controlAccentColor : .secondaryLabelColor))
            Text(verbatim: item.localizedTitle)
                .font(.system(size: 14))
                .foregroundColor(Color(isSelected ? NSColor.controlAccentColor : .labelColor))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .offset(y: -1)
            if isUpdating {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28)
                    .padding(.trailing, 2)
            } else if updateCount > 0 {
                UpdateBadge(count: updateCount)
                    .frame(width: 28, height: 18)
                    .offset(y: 1)
                    .padding(.trailing, 2)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 14)
        .frame(height: 36)
        .background {
            if isSelected {
                SelectionBackground()
            }
        }
    }

    @ViewBuilder private var icon: some View {
        if let image = NSImage(named: item.icon)
            ?? NSImage(systemSymbolName: item.icon, accessibilityDescription: nil)
        {
            let scale = min(1, 30 / image.size.width, 19 / image.size.height)
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .frame(width: image.size.width * scale, height: image.size.height * scale)
        } else {
            Color.clear
        }
    }
}

// These look like the parts of a sidebar in AppKit, on every version of macOS.

private struct SelectionBackground: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .selection
        view.wantsLayer = true
        view.layer?.cornerCurve = .continuous
        if #available(macOS 26, *) {
            view.layer?.cornerRadius = 8
        } else {
            view.layer?.cornerRadius = 5
        }
        return view
    }

    func updateNSView(_: NSVisualEffectView, context _: Context) {}
}

private struct UpdateBadge: NSViewRepresentable {
    let count: Int

    func makeNSView(context _: Context) -> NSButton {
        let button = BadgeButton(title: "", target: nil, action: nil)
        button.bezelStyle = .inline
        button.font = .boldSystemFont(ofSize: 12)
        button.refusesFirstResponder = true
        return button
    }

    func updateNSView(_ button: NSButton, context _: Context) {
        button.title = String(count)
    }

    /// Clicks go to the row
    private final class BadgeButton: NSButton {
        override func hitTest(_: NSPoint) -> NSView? {
            return nil
        }
    }
}
