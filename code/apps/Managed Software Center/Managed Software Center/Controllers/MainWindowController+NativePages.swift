//
//  MainWindowController+NativePages.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Cocoa
import SwiftUI
import WebKit

// Native pages are views that sit on top of the web view, which shows the Updates page and
// web sites that were added to the sidebar.
// The web view's history knows nothing about native pages, so the Back button uses ours.

/// Returns the page with this name, or nil if it's a web page
func nativePage(named name: String) -> NativePage? {
    if name == "updates" {
        return nil
    }
    let parts = name.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
    let kind = parts.first ?? ""
    let value = parts.count > 1 ? String(parts[1]) : ""
    switch kind {
    case "myitems":
        return MyItemsPage()
    case "categories":
        return CategoriesPage()
    case "category":
        return SoftwarePage(name: name, selection: ["", "all"].contains(value) ? .standard : .category(value))
    case "developer":
        return SoftwarePage(name: name, selection: value.isEmpty ? .standard : .developer(value))
    case "filter":
        return SoftwarePage(name: name, selection: value.isEmpty ? .standard : .search(value))
    case "detail":
        return DetailPage(optionalItemNamed: value, pageName: name)
    case "updatedetail":
        return DetailPage(updateWithIdentifier: value, pageName: name)
    default:
        // says that it could not be found
        return NativePage(name: name, layoutName: name, sidebarURL: nil, defaultLayout: [:])
    }
}

struct NativePageState {
    /// A web page we asked for that hasn't appeared yet
    enum WebPageRequest {
        /// It will be added to the history
        case newPage
        /// It's already in the history, and what comes after it will be removed
        case previousPage
    }

    var history = PageHistory<NativePage, WKBackForwardListItem>()
    var webPageRequest: WebPageRequest?

    /// Pages other than these lose their view, and with it their scroll position
    static let maxViews = 5
}

/// Takes keyboard focus like the web view does. Otherwise the search field would get it
/// when a page appears. SwiftUI doesn't scroll with the keyboard, so this does.
private final class NativePageHostingView: NSHostingView<NativePageView> {
    private var focusObservation: NSKeyValueObservation?
    /// True if a button in the page has focus. That needs full keyboard access.
    private var hasFocusInside = false

    override var acceptsFirstResponder: Bool { return true }
    override var canBecomeKeyView: Bool { return !isHiddenOrHasHiddenAncestor }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusObservation = window?.observe(\.firstResponder) { [weak self] _, _ in
            self?.focusDidMove()
        }
    }

    private func focusDidMove() {
        let hadFocusInside = hasFocusInside
        let focusedView = window?.firstResponder as? NSView
        hasFocusInside = focusedView.map { $0 !== self && $0.isDescendant(of: self) } ?? false
        if hasFocusInside, let focusedView {
            // Tab also goes to buttons that are out of view. Some space around them makes
            // the list load the rows that Tab goes to next.
            focusedView.scrollToVisible(
                focusedView.bounds.insetBy(dx: 0, dy: -bounds.height / 4))
        } else if hadFocusInside, focusedView == nil {
            // the button is gone, for example because its item is now installed
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, window.firstResponder === window,
                      self.canBecomeKeyView
                else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    private var spacePressesButton: Bool {
        if #available(macOS 27, *) {
            return hasFocusInside
        }
        // Older versions may not give the focused button a view of its own, so leave Space
        // to the page whenever its buttons can have focus.
        return NSApp.isFullKeyboardAccessEnabled
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.specialKey == .backTab, window?.firstResponder === nextValidKeyView {
            // SwiftUI would go from the first button to the last one
            window?.selectKeyView(preceding: self)
        } else if !scroll(with: event) {
            super.keyDown(with: event)
        }
    }

    /// The same keys and distances as in a web page
    private func scroll(with event: NSEvent) -> Bool {
        guard let scrollView = firstScrollView(in: self),
              let documentHeight = scrollView.documentView?.frame.height
        else { return false }
        let visibleHeight = scrollView.contentView.bounds.height
        let page = max(visibleHeight * 0.8, visibleHeight - 40)
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let distance: CGFloat
        switch (event.specialKey, modifiers) {
        case (.upArrow?, []): distance = -40
        case (.downArrow?, []): distance = 40
        case (.pageUp?, []), (.upArrow?, .option): distance = -page
        case (.pageDown?, []), (.downArrow?, .option): distance = page
        case (.home?, []), (.upArrow?, .command): distance = -documentHeight
        case (.end?, []), (.downArrow?, .command): distance = documentHeight
        default:
            // Space presses the button that has focus
            guard event.charactersIgnoringModifiers == " ", modifiers.isSubset(of: .shift),
                  !spacePressesButton
            else { return false }
            distance = modifiers == .shift ? -page : page
        }
        var bounds = scrollView.contentView.bounds
        bounds.origin.y += distance
        scrollView.contentView.scroll(to: scrollView.contentView.constrainBoundsRect(bounds).origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        return true
    }

    private func firstScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView { return scrollView }
        return view.subviews.lazy.compactMap { self.firstScrollView(in: $0) }.first
    }
}

extension MainWindowController {
    /// The native page that is in front of the web view. It stays there until the web page
    /// that replaces it is ready, to avoid a glimpse of the previous one.
    var currentNativePage: NativePage? {
        return nativePages.webPageRequest == nil ? nativePages.history.currentNativePage : nil
    }

    // MARK: Showing and updating

    /// Shows the native page with this name, if there is one
    func showNativePage(named name: String) -> Bool {
        if let page = currentNativePage, page.name == name {
            page.refresh(in: self)
            return true
        }
        guard let page = nativePage(named: name) else { return false }
        if page.isSearch, let currentPage = currentNativePage, currentPage.isSearch {
            nativePages.history.replaceCurrent(with: page)
            showCurrentNativePage()
            removeView(of: currentPage)
        } else {
            nativePages.history.open(page)
            showCurrentNativePage()
        }
        return true
    }

    private func showCurrentNativePage() {
        guard let page = nativePages.history.currentNativePage else { return }
        msc_debug_log("Showing native page \(page.name)")
        nativePages.webPageRequest = nil
        if webView.isLoading {
            webView.stopLoading()
        }
        pageLoadProgress?.stopAnimation(self)
        page.refresh(in: self)
        if page.view == nil {
            insertView(for: page)
        }
        let hadFocus = pageHasFocus
        page.view?.isHidden = false
        moveFocus(to: page.view, ifPageHadFocus: hadFocus)
        hideNativePages(except: page)
        page.model?.isVisible = true
        webView.isHidden = true
        highlightSidebarItem(forPageURL: page.url, fallback: page.sidebarURL)
        updateNavigateBackControls()
    }

    private func hideNativePages(except currentPage: NativePage?) {
        for page in nativePages.history.nativePages where page !== currentPage {
            page.view?.isHidden = true
            if page.model?.isVisible == true {
                page.model?.isVisible = false
            }
        }
        for page in nativePages.history.nativePages.filter({ $0.view != nil })
            .dropFirst(NativePageState.maxViews)
        {
            removeView(of: page)
        }
    }

    private func removeView(of page: NativePage) {
        page.view?.removeFromSuperview()
        page.view = nil
    }

    private func insertView(for page: NativePage) {
        guard let model = page.model, let superview = webView.superview else { return }
        let view = NativePageHostingView(rootView: NativePageView(model: model))
        view.translatesAutoresizingMaskIntoConstraints = false
        superview.addSubview(view, positioned: .above, relativeTo: webView)
        // same position as the web view
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: webView.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: webView.trailingAnchor),
            view.topAnchor.constraint(equalTo: webView.topAnchor),
            view.bottomAnchor.constraint(equalTo: webView.bottomAnchor),
        ])
        page.view = view
    }

    /// Opens a link from a native page
    func openNativePageLink(_ link: String) {
        let munkiScheme = "munki://"
        if link.hasPrefix(munkiScheme) {
            let quotedName = String(link.dropFirst(munkiScheme.count))
            if URL(string: link)?.host.map({ unquote($0) }) != unquote(quotedName) {
                // names of categories and developers can have characters that aren't
                // allowed in the host part of a URL, such as slashes
                _ = showNativePage(named: pageName(fromFilename: unquote(quotedName)))
                return
            }
        }
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased() else {
            msc_debug_log("Could not parse link \(link)")
            return
        }
        switch scheme {
        case "munki":
            handleMunkiURL(url)
        case "http", "https", "mailto":
            openExternalLink(link)
        default:
            msc_debug_log("Refused to open link \(link)")
        }
    }

    /// Names can have dots in them, so only our own extension is removed
    func pageName(fromFilename filename: String) -> String {
        return filename.hasSuffix(".html") ? String(filename.dropLast(5)) : filename
    }

    // MARK: Moving between pages

    /// Call before asking the web view for a page that isn't in the history
    func willRequestWebPage() {
        nativePages.webPageRequest = .newPage
    }

    /// Call when the web view starts to display a page
    func webPageDidAppear() {
        let request = nativePages.webPageRequest
        if request == nil, nativePages.history.currentNativePage != nil {
            // the user has opened a native page in the meantime
            return
        }
        nativePages.webPageRequest = nil
        let oldNativePages = nativePages.history.nativePages
        let webHistory = webView.backForwardList
        if let page = webHistory.currentItem {
            nativePages.history.webPageDidAppear(
                page, isNew: request == .newPage,
                knownPages: webHistory.backList + [page] + webHistory.forwardList)
        }
        removeViewsOfForgottenPages(oldNativePages)
        let hadFocus = pageHasFocus
        webView.isHidden = false
        moveFocus(to: webView, ifPageHadFocus: hadFocus)
        hideNativePages(except: nil)
    }

    /// True if keyboard focus is in a page, or nowhere. False if it's in the search field or
    /// the sidebar, where it has to stay.
    private var pageHasFocus: Bool {
        guard let focusedView = window?.firstResponder as? NSView else { return true }
        guard let pageArea = webView.superview else { return false }
        return focusedView.isDescendant(of: pageArea)
    }

    /// Hiding a view that has focus would move it to the search field, so call this first.
    private func moveFocus(to view: NSView?, ifPageHadFocus hadFocus: Bool) {
        window?.initialFirstResponder = view
        // Tab goes from the page to the search field, the sidebar and back to the page
        view?.nextKeyView = searchField
        sidebarList.nextKeyView = view
        if hadFocus {
            window?.makeFirstResponder(view)
        }
    }

    /// Call when the web view could not load a page
    func webPageDidFail(withError error: Error) {
        // a cancelled load means that we have already asked for something else
        if nativePages.webPageRequest != nil, (error as NSError).code != NSURLErrorCancelled {
            nativePages.webPageRequest = nil
            showCurrentNativePage()
        }
    }

    func navigateBack() {
        guard let previousPage = nativePages.history.previous else { return }
        switch previousPage {
        case .native:
            let oldNativePages = nativePages.history.nativePages
            nativePages.history.removeCurrent()
            removeViewsOfForgottenPages(oldNativePages)
            showCurrentNativePage()
        case let .web(page):
            nativePages.webPageRequest = .previousPage
            if webView.backForwardList.currentItem === page {
                // it's still there, behind the native page
                webView.reload()
            } else {
                webView.go(to: page)
            }
        }
    }

    private func removeViewsOfForgottenPages(_ oldPages: [NativePage]) {
        let pages = nativePages.history.nativePages
        for page in oldPages where !pages.contains(where: { $0 === page }) {
            removeView(of: page)
        }
    }

    /// Updates the Back button. There is none on pages that are in the sidebar.
    func updateNavigateBackControls() {
        let pageURL = currentNativePage?.url ?? webView.url?.absoluteString ?? ""
        if sidebarHasItemWithURL(pageURL) != -1 {
            let oldNativePages = nativePages.history.nativePages
            nativePages.history.removeAllButCurrent()
            removeViewsOfForgottenPages(oldNativePages)
        }
        navigateBackMenuItem.isEnabled = nativePages.history.previous != nil
        if navigateBackMenuItem.isEnabled {
            showNavigationToolbarItem()
        } else {
            hideNavigationToolbarItem()
        }
    }

    func highlightSidebarItem(forPageURL pageURL: String, fallback: MunkiURL?) {
        let itemIndex = sidebarHasItemWithURL(pageURL)
        if itemIndex != -1 {
            highlightSidebarItemByIndex(itemIndex)
        } else {
            // if we have no idea what type of page it is, highlight nothing
            highlightSidebarItemByPage(fallback?.rawValue ?? "")
        }
    }
}
