//
//  MainWindowController+WKNavigationDelegate.swift
//  Managed Software Center
//
//  Created by Greg Neagle on 6/28/25.
//  Copyright © 2025-2026 The Munki Project. All rights reserved.
//

import Cocoa
import WebKit

extension MainWindowController: WKNavigationDelegate {
    
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url {
            msc_debug_log("Got load request for \(url)")
            if navigationAction.targetFrame == nil {
                // new window target
                // open link in default browser instead of in our app's WebView
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
        }
        if let url = navigationAction.request.url, let scheme = url.scheme {
            msc_debug_log("Got URL scheme: \(scheme)")
            if scheme == "munki" {
                handleMunkiURL(url)
                decisionHandler(.cancel)
                return
            }
            if scheme == "mailto" {
                // open link in default mail client since WKWebView doesn't
                // forward these links natively
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }
    
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        if !(navigationResponse.canShowMIMEType) {
            if let url = navigationResponse.response.url {
                // open link in default browser instead of in our app's WebView
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }
    
    /// Returns index of a sidebar item that has the given page. -1 if none
    func sidebarHasItemWithURL(_ url: String) -> Int {
        // pages can have spaces in their names, which are written as %20 in some places
        let page = unquote(url)
        let normalizedPage = munkiURL(from: page)
        for (index, item) in sidebar_items.enumerated() {
            let itemPage = unquote(item.page)
            if itemPage == page || itemPage == normalizedPage {
                return index
            }
        }
        return -1
    }
    
    func webView(_ webView: WKWebView,
                 didStartProvisionalNavigation navigation: WKNavigation!) {
        // Animate progress spinner while we load a page and highlight the
        // proper toolbar button
        pageLoadProgress?.startAnimation(self)
        guard let main_url = webView.url else { return }
        msc_debug_log("Requested URL is \(main_url)")
        highlightSidebarItem(forPageURL: main_url.absoluteString, fallback: nil)
    }
    
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        webPageDidAppear()
    }
    
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // react to end of displaying a new page
        pageLoadProgress?.stopAnimation(self)
        clearCache()
        updateNavigateBackControls()
    }
    
    func webView(_ webView: WKWebView,
                 didFail navigation: WKNavigation!,
                 withError error: Error) {
        // Stop progress spinner and log error
        pageLoadProgress?.stopAnimation(self)
        msc_debug_log("Committed load error: \(error)")
        webPageDidFail(withError: error)
    }
    
    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        // Stop progress spinner and log
        pageLoadProgress?.stopAnimation(self)
        msc_debug_log("Provisional load error: \(error)")
        webPageDidFail(withError: error)
    }
}
