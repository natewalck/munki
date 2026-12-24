//
//  MainWindowController+NativePages.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Cocoa
import SwiftUI
import WebKit

// My Items is a native view that sits on top of the web view, which still shows all
// other pages. The web view's history knows nothing about My Items, so we keep track
// of which web pages were opened from it to make the Back button work.

struct NativePageState {
    /// True if My Items is the current page
    var isShowingMyItems = false
    /// True from the moment we ask for a web page until it's there to replace My Items
    var isLeavingMyItems = false
    /// True if the page we're leaving for is new, and not one we're going back to
    var isOpeningNewPage = false
    /// True if the user got to My Items with the Back button
    var didGoBackToMyItems = false
    /// Web pages for which the Back button leads to My Items
    var pagesOpenedFromMyItems = [WKBackForwardListItem]()

    var myItemsModel: NativePageModel?
    var myItemsView: NSView?
}

extension MainWindowController {
    var isShowingMyItems: Bool {
        return nativePages.isShowingMyItems
    }

    func isMyItemsPage(_ name: String) -> Bool {
        return ["myitems", "myitems.html"].contains(name)
    }

    // MARK: Showing and updating

    func showMyItemsPage(goingBack: Bool = false) {
        msc_debug_log("Showing native My Items page")
        nativePages.isLeavingMyItems = false
        nativePages.isOpeningNewPage = false
        nativePages.didGoBackToMyItems = goingBack
        nativePages.isShowingMyItems = true
        if webView.isLoading {
            webView.stopLoading()
        }
        pageLoadProgress?.stopAnimation(self)
        updateMyItemsPage()
        if nativePages.myItemsView == nil {
            insertMyItemsView()
        }
        nativePages.myItemsView?.isHidden = false
        webView.isHidden = true
        highlightMyItemsInSidebar()
        updateNavigateBackControls()
    }

    /// Displays the current items, layout and wording
    func updateMyItemsPage() {
        let revision = (nativePages.myItemsModel?.content.revision ?? 0) + 1
        let content = myItemsPageContent(revision: revision)
        let items = myItemsLayoutItems(for: content)
        if let model = nativePages.myItemsModel {
            model.content = content
            model.items = items
            return
        }
        nativePages.myItemsModel = NativePageModel(
            content: content,
            items: items,
            performAction: { [weak self] action, item in
                switch action {
                case .itemAction:
                    self?.actionButtonClicked(item.id)
                }
            },
            openLink: { [weak self] link in
                self?.openNativePageLink(link)
            }
        )
    }

    /// Displays the current status of one item
    func updateMyItemsPage(for item: OptionalItem) {
        if let model = nativePages.myItemsModel {
            model.update(layoutItem(from: item, for: model.content))
        }
    }

    private func insertMyItemsView() {
        guard let model = nativePages.myItemsModel, let superview = webView.superview else {
            return
        }
        let view = NSHostingView(rootView: NativePageView(model: model))
        view.translatesAutoresizingMaskIntoConstraints = false
        superview.addSubview(view, positioned: .above, relativeTo: webView)
        // same position as the web view
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: webView.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: webView.trailingAnchor),
            view.topAnchor.constraint(equalTo: webView.topAnchor),
            view.bottomAnchor.constraint(equalTo: webView.bottomAnchor),
        ])
        nativePages.myItemsView = view
    }

    private func openNativePageLink(_ link: String) {
        guard let url = URL(string: link), let scheme = url.scheme else {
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

    // MARK: Moving between My Items and web pages

    /// Call before asking the web view for another page. My Items stays visible until
    /// the web page is ready, to avoid a glimpse of the previous one.
    func leaveMyItemsPage(openingNewPage: Bool) {
        guard nativePages.isShowingMyItems else { return }
        nativePages.isShowingMyItems = false
        nativePages.isLeavingMyItems = true
        nativePages.isOpeningNewPage = openingNewPage
    }

    /// Call when the web view starts to display a page
    func webPageDidAppear() {
        guard nativePages.isLeavingMyItems else { return }
        nativePages.isLeavingMyItems = false
        nativePages.myItemsView?.isHidden = true
        webView.isHidden = false
        guard nativePages.isOpeningNewPage else { return }
        nativePages.isOpeningNewPage = false
        let history = webView.backForwardList
        // forget pages that are no longer in the web view's history
        nativePages.pagesOpenedFromMyItems.removeAll { page in
            !history.backList.contains { $0 === page }
        }
        if let page = history.currentItem {
            nativePages.pagesOpenedFromMyItems.append(page)
        }
    }

    /// Call when the web view could not load a page
    func webPageDidFail(withError error: Error) {
        // a cancelled load means that we have already asked for something else
        if nativePages.isLeavingMyItems, (error as NSError).code != NSURLErrorCancelled {
            showMyItemsPage(goingBack: nativePages.didGoBackToMyItems)
        }
    }

    func navigateBack() {
        if nativePages.isShowingMyItems {
            leaveMyItemsPage(openingNewPage: false)
            if nativePages.didGoBackToMyItems {
                // the web view still has the page that was opened from My Items
                webView.goBack()
            } else {
                // the web view still has the page that was there before My Items
                webView.reload()
            }
        } else if wasCurrentWebPageOpenedFromMyItems {
            showMyItemsPage(goingBack: true)
        } else {
            webView.goBack()
        }
    }

    private var wasCurrentWebPageOpenedFromMyItems: Bool {
        guard let currentPage = webView.backForwardList.currentItem else { return false }
        return nativePages.pagesOpenedFromMyItems.contains { $0 === currentPage }
    }

    func updateNavigateBackControls() {
        let canGoBack: Bool
        let pageURL: URL?
        if nativePages.isShowingMyItems {
            canGoBack = nativePages.didGoBackToMyItems ? webView.canGoBack : webView.url != nil
            pageURL = URL(string: MunkiURL.myItems.rawValue)
        } else {
            canGoBack = webView.canGoBack || wasCurrentWebPageOpenedFromMyItems
            pageURL = webView.url
        }
        let onSidebarPage = pageURL.map { sidebarHasItemWithURL($0) != -1 } ?? false
        navigateBackMenuItem.isEnabled = canGoBack && !onSidebarPage
        if navigateBackMenuItem.isEnabled {
            showNavigationToolbarItem()
        } else {
            hideNavigationToolbarItem()
        }
    }

    private func highlightMyItemsInSidebar() {
        highlightSidebarItemByPage(MunkiURL.myItems.rawValue)
    }
}
