//
//  MainContentViewController.swift
//  Managed Software Center
//
//  Created by Greg Neagle on 6/25/25.
//  Copyright © 2025-2026 The Munki Project. All rights reserved.
//

import Cocoa

/// Native pages and web sites fill this view.
class MainContentViewController: NSViewController {
    override func loadView() {
        view = MainContentView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
    }

    /// Adds a page that covers the whole view, except what is below the sidebar
    func addPage(_ page: NSView, positioned position: NSWindow.OrderingMode) {
        page.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(page, positioned: position, relativeTo: nil)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            page.topAnchor.constraint(equalTo: view.topAnchor),
            page.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }
}

/// Has keyboard focus until the first page appears. Otherwise the search field would get it,
/// and keep it.
private final class MainContentView: NSView {
    override var acceptsFirstResponder: Bool { return true }
}
