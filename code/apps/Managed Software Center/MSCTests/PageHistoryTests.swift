//
//  PageHistoryTests.swift
//  MSCTests
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Testing

private final class FakePage {
    let name: String

    init(_ name: String) {
        self.name = name
    }
}

private typealias History = PageHistory<FakePage, FakePage>

private extension PageHistory where NativePage == FakePage, WebPage == FakePage {
    var names: [String] {
        return pages.map {
            switch $0 {
            case let .native(page): return "native " + page.name
            case let .web(page): return "web " + page.name
            }
        }
    }
}

struct PageHistoryTests {
    private let software = FakePage("software")
    private let detail = FakePage("detail")
    private let myItems = FakePage("myitems")

    @Test func nativeAndWebPagesShareOneHistory() {
        var history = History()
        history.webPageDidAppear(software, isNew: true, knownPages: [software])
        history.open(myItems)
        history.webPageDidAppear(detail, isNew: true, knownPages: [software, detail])
        #expect(history.names == ["web software", "native myitems", "web detail"])
        #expect(history.currentNativePage == nil)

        // back to the native page
        history.removeCurrent()
        #expect(history.currentNativePage === myItems)

        // and from there to the first web page
        history.webPageDidAppear(software, isNew: false, knownPages: [software, detail])
        #expect(history.names == ["web software"])
        #expect(history.previous == nil)
    }

    @Test func reloadingAWebPageKeepsTheHistory() {
        var history = History()
        history.open(myItems)
        history.webPageDidAppear(detail, isNew: true, knownPages: [detail])
        history.webPageDidAppear(detail, isNew: true, knownPages: [detail])
        history.webPageDidAppear(detail, isNew: false, knownPages: [detail])
        #expect(history.names == ["native myitems", "web detail"])
    }

    @Test func linksInsideWebPagesAreAdded() {
        var history = History()
        history.webPageDidAppear(software, isNew: true, knownPages: [software])
        history.webPageDidAppear(detail, isNew: false, knownPages: [software, detail])
        #expect(history.names == ["web software", "web detail"])
    }

    /// The web view reuses its current page if we ask for the same address again
    @Test func theSameWebPageCanAppearTwice() {
        var history = History()
        history.webPageDidAppear(detail, isNew: true, knownPages: [detail])
        history.open(myItems)
        history.webPageDidAppear(detail, isNew: true, knownPages: [detail])
        history.open(software)
        history.webPageDidAppear(detail, isNew: false, knownPages: [detail])
        #expect(history.names == ["web detail", "native myitems", "web detail"])
    }

    @Test func pagesTheWebViewForgotAreRemoved() {
        var history = History()
        history.webPageDidAppear(software, isNew: true, knownPages: [software])
        history.open(myItems)
        history.webPageDidAppear(detail, isNew: true, knownPages: [detail])
        #expect(history.names == ["native myitems", "web detail"])
    }

    @Test func onlyTheCurrentPageIsLeftOnPagesWithoutABackButton() {
        var history = History()
        history.removeAllButCurrent()
        #expect(history.pages.isEmpty)
        history.open(software)
        history.open(detail)
        history.open(myItems)
        #expect(history.nativePages.map { $0.name } == ["myitems", "detail", "software"])
        history.removeAllButCurrent()
        #expect(history.names == ["native myitems"])
    }
}
