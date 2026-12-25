//
//  AppDelegate.swift
//  MunkiStatus
//
//  Created by Greg Neagle on 5/18/18.
//  Copyright © 2018-2026 The Munki Project. All rights reserved.
//

import Cocoa
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusSession = StatusSession()
    private var statusWindow: NSWindow?
    private var logWindowController: LogWindowController?

    var blurredBackground: BackgroundBlurrer?

    func applicationWillFinishLaunching(_: Notification) {
        if atLoginWindow() {
            // don't show menu bar
            NSMenu.setMenuBarVisible(false)
            // make sure we're active
            NSApp.activate(ignoringOtherApps: true)
        }
        showStatusWindow()
    }

    func applicationDidFinishLaunching(_: Notification) {
        // draw our loginwindow masking windows if needed
        if atLoginWindow() {
            blurBackground()
        }
        // If bootstrapping, and on AC or battery over 50% (Intel) 30% (Apple Silicon) assert NoDisplaySleep
        if isBootstrapping(), atLoginWindow() {
            createNoDisplaySleepAssertion()
        }
        // Prevent automatic relaunching at login on Lion+
        if NSApp.responds(to: #selector(NSApplication.disableRelaunchOnLogin)) {
            NSApp.disableRelaunchOnLogin()
        }
    }

    func applicationWillTerminate(_: Notification) {
        // Release display sleep assertion if it exists
        releaseDisplaySleepAssertion()
    }

    private func showStatusWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 338),
            styleMask: .titled,
            backing: .buffered,
            defer: true
        )
        window.title = NSLocalizedString("Managed Software Center", comment: "Status window title")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: StatusView(session: statusSession))
        if let screen = NSScreen.main {
            // in the middle of the screen, which is lower than center() puts it
            window.setFrameOrigin(NSPoint(
                x: (screen.frame.midX - window.frame.width / 2).rounded(),
                y: (screen.frame.midY - window.frame.height / 2).rounded()
            ))
        }
        showAboveLoginWindow(window)
        statusWindow = window
        statusSession.activate = { [weak window] in window?.orderFrontRegardless() }
        statusSession.start()
        window.orderFrontRegardless()
    }

    @IBAction func showLogWindow(_: Any) {
        if logWindowController == nil {
            let controller = LogWindowController(logFile: URL(fileURLWithPath: logFilePref()))
            if let window = controller.window {
                showAboveLoginWindow(window)
            }
            logWindowController = controller
        }
        logWindowController?.showWindow(self)
    }

    private func showAboveLoginWindow(_ window: NSWindow) {
        if atLoginWindow() {
            window.canBecomeVisibleWithoutLogin = true
            window.level = statusWindowLevel
        }
    }

    func blurBackground() {
        blurredBackground = BackgroundBlurrer()
    }
}
