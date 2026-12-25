//
//  SettingsWindow.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import AppKit
import SwiftUI

final class SettingsWindowController: NSWindowController {
    init(title: String) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 684, height: 100),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: true
        )
        window.title = title
        window.contentView = NSHostingView(rootView: SettingsView(settings: NotificationSettings()))
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// When managedsoftwareupdate may tell this person about updates. It reads these preferences.
private final class NotificationSettings: ObservableObject {
    @Published var isRestricted: Bool {
        didSet { save() }
    }

    @Published var selectedHours: Set<Int> {
        didSet { save() }
    }

    let hours = NotificationHours(
        start: munkiPref("MSCAllowedNotificationWindowStart") as? Int ?? 0,
        end: munkiPref("MSCAllowedNotificationWindowEnd") as? Int ?? 24
    )

    init() {
        let defaults = UserDefaults.standard
        isRestricted = defaults.bool(forKey: "UseNotificationTimes")
        selectedHours = hours.selection(from: defaults.array(forKey: "NotificationHours") as? [Int] ?? [])
    }

    private func save() {
        UserDefaults.standard.set(isRestricted, forKey: "UseNotificationTimes")
        UserDefaults.standard.set(hours.list(selectedHours), forKey: "NotificationHours")
    }
}

private struct SettingsView: View {
    @ObservedObject var settings: NotificationSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Toggle(isOn: $settings.isRestricted) {
                Text(verbatim: MSCLocalizedString(
                    "Restrict update notifications to selected hours",
                    comment: "Restrict update notifications checkbox label"
                ))
            }
            .toggleStyle(.checkbox)
            .accessibilityIdentifier("settings.restrict-notifications")
            if settings.isRestricted {
                HoursSelector(hours: settings.hours, selection: $settings.selectedHours)
                    .frame(width: 620, height: 24)
                    .padding(.leading, 23)
            }
        }
        .padding(20)
        .frame(width: 684, height: 100, alignment: .topLeading)
    }
}
