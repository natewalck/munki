//
//  PageHistory.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

/// The pages the Back button can return to, ending with the current one.
///
/// The web view has its own history, which knows nothing about native pages. This
/// one has both kinds, in the order they were opened.
struct PageHistory<NativePage: AnyObject, WebPage: AnyObject> {
    enum Page {
        case native(NativePage)
        case web(WebPage)
    }

    private(set) var pages = [Page]()

    var current: Page? { return pages.last }

    var previous: Page? { return pages.dropLast().last }

    var currentNativePage: NativePage? {
        if case let .native(page) = pages.last { return page }
        return nil
    }

    /// Newest first
    var nativePages: [NativePage] {
        return pages.reversed().compactMap {
            if case let .native(page) = $0 { return page }
            return nil
        }
    }

    mutating func open(_ page: NativePage) {
        pages.append(.native(page))
    }

    /// Call when the web view starts to display a page.
    /// - Parameters:
    ///   - page: The web view's current page
    ///   - isNew: True if we asked for this page. It can still be one that is in the
    ///     history: the web view reuses its current page if we ask for the same address.
    ///   - knownPages: All pages in the web view's history
    mutating func webPageDidAppear(_ page: WebPage, isNew: Bool, knownPages: [WebPage]) {
        pages.removeAll {
            if case let .web(oldPage) = $0 {
                return !knownPages.contains { $0 === oldPage }
            }
            return false
        }
        if isNew {
            if case let .web(currentPage) = pages.last, currentPage === page { return }
            pages.append(.web(page))
            return
        }
        // we either went back to a page, or the user followed a link in a web page
        let index = pages.lastIndex {
            if case let .web(oldPage) = $0 { return oldPage === page }
            return false
        }
        if let index {
            pages.removeSubrange((index + 1)...)
        } else {
            pages.append(.web(page))
        }
    }

    mutating func removeCurrent() {
        _ = pages.popLast()
    }

    mutating func replaceCurrent(with page: NativePage) {
        removeCurrent()
        open(page)
    }

    /// Call when the current page has no Back button
    mutating func removeAllButCurrent() {
        pages.removeFirst(max(pages.count - 1, 0))
    }
}
