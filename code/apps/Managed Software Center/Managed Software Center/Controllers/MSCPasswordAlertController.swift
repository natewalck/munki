//
//  MSCPasswordAlertController.swift
//  Managed Software Center
//
//  Created by Greg Neagle on 7/17/18.
//  Copyright © 2018-2026 The Munki Project. All rights reserved.
//

import AppKit
import SwiftUI

/// Asks for the login password, so that Munki can unlock the startup disk after a restart.
final class MSCPasswordAlertController: NSObject {
    private let entry = PasswordEntry()

    func promptForPasswordForAuthRestart() {
        let alert = NSAlert()
        let allowButton = alert.addButton(
            withTitle: MSCLocalizedString("Allow", comment: "Allow button text"))
        let denyButton = alert.addButton(
            withTitle: MSCLocalizedString("Deny", comment: "Deny button text"))
        denyButton.keyEquivalent = "\u{1B}"
        alert.messageText = MSCLocalizedString(
            "Managed Software Center wants to unlock the startup disk after " +
            "restarting to complete all pending updates.",
            comment: "Password prompt title")
        alert.informativeText = MSCLocalizedString(
            "To allow this, enter your login password.",
            comment: "Password explanation")
        // the alert stays open until the password is right, so Allow can't simply end it
        allowButton.target = self
        allowButton.action = #selector(verifyPassword)

        let passwordView = NSHostingView(rootView: PasswordView(entry: entry) {
            allowButton.performClick(nil)
        })
        passwordView.frame = NSRect(x: 0, y: 0, width: 317, height: 22)
        alert.accessoryView = passwordView
        alert.window.initialFirstResponder = passwordView

        // the button doesn't retain its target
        let result = withExtendedLifetime(self) { alert.runModal() }
        alert.window.orderOut(nil)
        entry.password = ""
        if result == .alertFirstButtonReturn {
            msc_log("user", "stored password for auth restart")
        } else if result == .alertSecondButtonReturn {
            msc_log("user", "denied password for auth restart")
        }
    }

    @objc private func verifyPassword(_ sender: NSButton) {
        let username = NSUserName()
        if verifyODPassword(username: username, password: entry.password) {
            _ = storePassword(entry.password, forUserName: username)
            NSApplication.shared.stopModal(withCode: .alertFirstButtonReturn)
        } else if let window = sender.window {
            shake(window)
        }
    }

    private func shake(_ the_window: NSWindow) {
        // Uses CoreAnimation to "shake" the alert window
        // adapted from here:
        // http://stackoverflow.com/questions/10517386/how-to-give-nswindow-a-shake-effect-as-saying-no-as-in-login-failure-window/23491643#23491643
        
        let numberOfShakes = 3
        let durationOfShake = 0.5
        let vigourOfShake = 0.05
        
        let frame = the_window.frame
        let shakeAnimation = CAKeyframeAnimation()
        
        let shakePath = CGMutablePath()
        shakePath.move(to: CGPoint(x: NSMinX(frame), y: NSMinY(frame)))
        for _ in 1...numberOfShakes {
            shakePath.addLine(to: CGPoint(x: NSMinX(frame) - frame.size.width * CGFloat(vigourOfShake), y: NSMinY(frame)))
            shakePath.addLine(to: CGPoint(x: NSMinX(frame) + frame.size.width * CGFloat(vigourOfShake), y: NSMinY(frame)))
        }
        shakePath.closeSubpath()
        shakeAnimation.path = shakePath
        shakeAnimation.duration = durationOfShake
        
        let frameOriginKey = "frameOrigin"
        the_window.animations = [frameOriginKey: shakeAnimation]
        the_window.animator().setFrameOrigin(frame.origin)
    }
}

private final class PasswordEntry: ObservableObject {
    @Published var password = ""
}

private struct PasswordView: View {
    @ObservedObject var entry: PasswordEntry
    let submit: () -> Void
    @FocusState private var isFocused: Bool

    private let label = MSCLocalizedString("Password:", comment: "Password label")

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .fixedSize()
                .accessibilityHidden(true)
            SecureField("", text: $entry.password)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(submit)
                .accessibilityLabel(label)
                .accessibilityIdentifier("password.field")
        }
        // in line with the text above
        .padding(.leading, 3)
        .onAppear { isFocused = true }
    }
}
