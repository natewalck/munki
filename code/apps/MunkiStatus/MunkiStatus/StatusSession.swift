//
//  StatusSession.swift
//  MunkiStatus
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import AppKit

/// What managedsoftwareupdate says it is doing. Ends the app when it stops or never starts.
final class StatusSession: NSObject, ObservableObject {
    @Published private(set) var message = NSLocalizedString("Starting...", comment: "managedsoftwareupdate message")
    @Published private(set) var detail = ""
    /// nil if it's not known how much is done
    @Published private(set) var percentDone: Double?
    @Published private(set) var isStopButtonVisible = true
    @Published private(set) var isStopButtonEnabled = true
    @Published var isShowingRestartAlert = false

    /// Called when managedsoftwareupdate wants the window in front
    var activate: () -> Void = {}

    private static let statusUpdate = Notification.Name("com.googlecode.munki.managedsoftwareupdate.statusUpdate")
    private static let stopRequestFlag = "/private/tmp/com.googlecode.munki.managedsoftwareupdate.stop_requested"
    private static let checksBeforeTimeout = 6

    private var timer: Timer?
    private var checksLeft = StatusSession.checksBeforeTimeout
    private var gotStatusUpdate = false
    private var sawProcess = false
    private var isStopRequested = false

    func start() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(updateStatus(_:)),
            name: Self.statusUpdate,
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            // timers fire on the thread that made them, here the main one
            MainActor.assumeIsolated { self?.checkProcess() }
        }
    }

    /// Asks managedsoftwareupdate to stop
    func requestStop() {
        isStopRequested = true
        isStopButtonEnabled = false
        FileManager.default.createFile(atPath: Self.stopRequestFlag, contents: nil)
    }

    private func quit() {
        DistributedNotificationCenter.default().removeObserver(self)
        stopTimer()
        NSApp.terminate(self)
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: Is managedsoftwareupdate still running?

    private func checkProcess() {
        if haveElCapPolicyBanner, atLoginWindow() {
            // stay in front of the policy banner
            NSApp.activate(ignoringOtherApps: true)
        }
        // a recent status update means that it's running
        if gotStatusUpdate || managedsoftwareupdateInstanceRunning() {
            gotStatusUpdate = false
            sawProcess = true
            checksLeft = Self.checksBeforeTimeout
            return
        }
        checksLeft -= 1
        if checksLeft == 0 {
            print("status session failed: process \(sawProcess ? "unexpectedly quit" : "never started")")
            quit()
        }
    }

    // MARK: Status updates

    @objc private func updateStatus(_ notification: Notification) {
        gotStatusUpdate = true
        guard let info = notification.userInfo else { return }
        if let message = info["message"] as? String {
            self.message = localized(message)
        }
        if let detail = info["detail"] as? String {
            self.detail = localized(detail)
        }
        if let percent = info["percent"] {
            percentDone = percentage(percent)
        }
        if !isStopRequested {
            if let isVisible = info["stop_button_visible"] as? Bool {
                isStopButtonVisible = isVisible
            }
            if let isEnabled = info["stop_button_enabled"] as? Bool {
                isStopButtonEnabled = isEnabled
            }
        }
        switch info["command"] as? String {
        case "activate":
            NSApp.activate(ignoringOtherApps: true)
            activate()
        case "showRestartAlert":
            stopTimer()
            isShowingRestartAlert = true
        case "quit":
            quit()
        default:
            break
        }
    }

    private func localized(_ text: String) -> String {
        return Bundle.main.localizedString(forKey: text, value: text, table: nil)
    }

    /// Returns nil if the value is negative or not a number
    private func percentage(_ value: Any) -> Double? {
        guard let percent = (value as? String).flatMap(Double.init) ?? value as? Double,
              percent >= 0
        else { return nil }
        return min(percent, 100)
    }
}
