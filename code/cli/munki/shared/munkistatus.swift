//
//  munkistatus.swift
//  munki
//
//  Created by Greg Neagle on 8/6/24.
//  Copyright 2024-2026 The Munki Project. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//       https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.

import Foundation

/// a Singleton class that contains our current status for display
final class MunkiStatusInfo: Sendable {
    static let shared = MunkiStatusInfo()

    /// guards the status, since downloads that run at the same time change it
    private let currentStatus = Locked<PlistDict>([
        "message": "",
        "detail": "",
        "percent": -1,
        "stop_button_visible": true,
        "stop_button_enabled": true,
        "command": "",
        "pid": ProcessInfo.processInfo.processIdentifier,
    ])

    var status: PlistDict {
        return currentStatus.value
    }

    func set(_ value: Any, for key: String) {
        currentStatus.withLock { $0[key] = value }
    }

    private init() {}
}

/// Uses launchd KeepAlive path so it launches from a launchd agent
/// in the correct context.
/// This is more complicated to set up, but makes Apple (and launchservices) happier.
/// There needs to be a launch agent that is triggered when the launchfile is created;
/// and that launch agent then runs MunkiStatus.app.
/// Note: this only works at the loginwindow, since the LaunchAgent is only
/// loaded at the loginwindow.
func munkiStatusLaunch() {
    let launchfile = "/var/run/com.googlecode.munki.MunkiStatus"
    if FileManager.default.createFile(atPath: launchfile, contents: nil) {
        usleep(1_000_000)
        try? FileManager.default.removeItem(atPath: launchfile)
        repeatStatusWhileMunkiStatusStarts()
    } else {
        printStderr("Couldn't create launchpath \(launchfile)")
    }
}

/// MunkiStatus misses anything we post before it is ready, which can take longer than
/// munkiStatusLaunch() waits. The next message may be minutes away, so post the
/// current status again for a while.
private func repeatStatusWhileMunkiStatusStarts() {
    Thread.detachNewThread {
        for _ in 0 ..< 30 {
            sleep(1)
            postStatusNotification()
        }
    }
}

/// Post a status notification
func postStatusNotification() {
    let NOTIFICATION_NAME = "com.googlecode.munki.managedsoftwareupdate.statusUpdate"
    let dnc = DistributedNotificationCenter.default()
    dnc.postNotificationName(
        NSNotification.Name(rawValue: NOTIFICATION_NAME),
        object: nil,
        userInfo: MunkiStatusInfo.shared.status,
        options: [.deliverImmediately, .postToAllSessions]
    )
}

/// Sets the status message.
func munkiStatusMessage(_ text: String) {
    MunkiStatusInfo.shared.set(text, for: "message")
    postStatusNotification()
}

/// Sets the detail text.
func munkiStatusDetail(_ text: String) {
    MunkiStatusInfo.shared.set(text, for: "detail")
    postStatusNotification()
}

func munkiStatusPercent(_ percentage: Int) {
    MunkiStatusInfo.shared.set(percentage, for: "percent")
    postStatusNotification()
}

/// Sets the progress indicator to 0-100 percent done.
/// If you pass a negative number, the progress indicator
/// is shown as an indeterminate indicator.
func munkiStatusHideStopButton() {
    // Tells MunkiStatus/MSC to hide the stop button.
    MunkiStatusInfo.shared.set(false, for: "stop_button_visible")
    postStatusNotification()
}

/// Tells MunkiStatus/MSC to show the stop button.
func munkiStatusShowStopButton() {
    MunkiStatusInfo.shared.set(true, for: "stop_button_visible")
    postStatusNotification()
}

/// Tells MunkiStatus/MSC to disable the stop button.
func munkiStatusDisableStopButton() {
    MunkiStatusInfo.shared.set(false, for: "stop_button_enabled")
    postStatusNotification()
}

/// Tells MunkiStatus/MSC to enable the stop button.
func munkiStatusEnableStopButton() {
    MunkiStatusInfo.shared.set(true, for: "stop_button_enabled")
    postStatusNotification()
}

/// Tells MunkiStatus to bring its window to the front
func munkiStatusActivate() {
    MunkiStatusInfo.shared.set("activate", for: "command")
    postStatusNotification()
    // commands should be cleared after they are sent
    MunkiStatusInfo.shared.set("", for: "command")
}

/// Tells MunkiStatus to quit
func munkiStatusQuit() {
    MunkiStatusInfo.shared.set("quit", for: "command")
    postStatusNotification()
    // commands should be cleared after they are sent
    MunkiStatusInfo.shared.set("", for: "command")
}

/// Tells MunkiStatus to display a restart alert
func munkiStatusRestartAlert() {
    MunkiStatusInfo.shared.set("showRestartAlert", for: "command")
    postStatusNotification()
    // commands should be cleared after they are sent
    MunkiStatusInfo.shared.set("", for: "command")
}
