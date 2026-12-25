//
//  BlockingAppsSheet.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import AppKit
import SwiftUI

/// What the sheet with blocking applications shows
final class BlockingAppsModel: ObservableObject {
    struct App: Identifiable {
        enum State: Equatable {
            case running
            case quitting(since: Date)
            /// It didn't quit in time
            case offeringForceQuit
            /// We can't quit it, or aren't allowed to
            case needsManualQuit
        }

        let id = UUID()
        let displayName: String
        /// Path of the application, or of the executable if it isn't in one
        let path: String
        let icon: NSImage?
        var state: State
    }

    enum Action {
        case quitApps, updateOthers, cancel
        case forceQuit(App)
    }

    /// The applications that are still open
    @Published var apps: [App]
    @Published var reopensApps = true
    @Published var hasTriedToQuit = false
    @Published var canUpdateOthers: Bool

    /// The list keeps its height when applications quit
    let initialAppCount: Int
    let offersToReopen: Bool
    let offersToUpdateOthers: Bool
    var perform: (Action) -> Void = { _ in }

    init(apps: [App], offersToReopen: Bool, offersToUpdateOthers: Bool, canUpdateOthers: Bool) {
        self.apps = apps
        self.offersToReopen = offersToReopen
        self.offersToUpdateOthers = offersToUpdateOthers
        self.canUpdateOthers = canUpdateOthers
        initialAppCount = apps.count
    }

    func setState(_ state: App.State, forPath path: String) {
        for index in apps.indices where apps[index].path == path && apps[index].state != state {
            apps[index].state = state
        }
    }
}

struct BlockingAppsSheet: View {
    @ObservedObject var model: BlockingAppsModel

    private static let contentWidth: CGFloat = 272
    private static let rowHeight: CGFloat = 32
    private static let rowSpacing: CGFloat = 4
    private static let maxVisibleRows = 6

    var body: some View {
        VStack(spacing: 8) {
            wrappingText(MSCLocalizedString(
                "Conflicting applications running",
                comment: "Blocking Apps Running title"
            ))
            .font(.system(size: NSFont.systemFontSize, weight: .bold))
            wrappingText(MSCLocalizedString(
                "You must quit these applications before proceeding with installation or removal:",
                comment: "Blocking Apps Running detail for auto-quit sheet"
            ))
            .font(.system(size: NSFont.smallSystemFontSize))
            .foregroundColor(.secondary)
            appList
            if model.offersToReopen {
                Toggle(isOn: $model.reopensApps) {
                    Text(verbatim: MSCLocalizedString(
                        "Reopen applications after update",
                        comment: "Reopen apps after update checkbox"
                    ))
                    .fixedSize()
                }
                .toggleStyle(.checkbox)
                .frame(height: 16)
                .accessibilityIdentifier("blockingapps.reopen")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
            }
            buttons
        }
        .padding([.horizontal, .top], 24)
        .padding(.bottom, 16)
        .fixedSize()
    }

    private func wrappingText(_ text: String) -> some View {
        Text(verbatim: text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(idealWidth: Self.contentWidth, maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Applications

    private var appList: some View {
        let visibleRows = min(model.initialAppCount, Self.maxVisibleRows)
        let scrolls = model.initialAppCount > Self.maxVisibleRows
        return Group {
            if scrolls {
                ScrollView { rows.padding(.leading, 1) }
            } else {
                rows
            }
        }
        .frame(idealWidth: Self.contentWidth, maxWidth: .infinity)
        .frame(height: CGFloat(visibleRows) * (Self.rowHeight + Self.rowSpacing) + 8, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay {
            if scrolls {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color(NSColor.separatorColor))
            }
        }
    }

    private var rows: some View {
        VStack(spacing: Self.rowSpacing) {
            ForEach(model.apps) { app in
                row(app)
            }
        }
        .padding(.vertical, 4)
    }

    private func row(_ app: BlockingAppsModel.App) -> some View {
        HStack(spacing: 8) {
            if let icon = app.icon {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: app.displayName)
                    .font(.system(size: NSFont.systemFontSize))
                    .truncationMode(.tail)
                if app.state == .needsManualQuit {
                    Text(verbatim: MSCLocalizedString(
                        "Manual quit required",
                        comment: "Manual quit required label"
                    ))
                    .font(.system(size: 10))
                    .foregroundColor(Color(NSColor.systemOrange))
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            status(of: app)
        }
        .padding(.leading, 4)
        .padding(.trailing, 12)
        .frame(height: Self.rowHeight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("blockingapps.app.\(app.displayName)")
    }

    @ViewBuilder private func status(of app: BlockingAppsModel.App) -> some View {
        switch app.state {
        case .running, .needsManualQuit:
            EmptyView()
        case .quitting:
            ProgressView()
                .controlSize(.small)
                .frame(width: 16, height: 16)
        case .offeringForceQuit:
            Button {
                model.perform(.forceQuit(app))
            } label: {
                Text(verbatim: MSCLocalizedString("Force Quit", comment: "Force Quit button title"))
                    .font(.system(size: 10))
            }
            .controlSize(.small)
            .fixedSize()
            .accessibilityIdentifier("blockingapps.forcequit.\(app.displayName)")
        }
    }

    // MARK: Buttons

    /// All as wide as the widest one
    private var buttons: some View {
        VStack(spacing: 8) {
            button(
                MSCLocalizedString("Quit Apps and Update", comment: "Quit Apps and Update button title"),
                id: "quit", action: .quitApps
            )
            .keyboardShortcut(.defaultAction)
            .disabled(model.hasTriedToQuit)
            if model.offersToUpdateOthers {
                button(
                    MSCLocalizedString("Skip and Update Others", comment: "Skip and Update Others button title"),
                    id: "updateothers", action: .updateOthers
                )
                .disabled(!model.canUpdateOthers)
            }
            button(
                MSCLocalizedString("Cancel", comment: "Cancel button title/short action text"),
                id: "cancel", action: .cancel
            )
            .keyboardShortcut(.cancelAction)
        }
        .controlSize(.large)
        .frame(minWidth: 228)
        .fixedSize()
    }

    private func button(_ title: String, id: String, action: BlockingAppsModel.Action) -> some View {
        Button {
            model.perform(action)
        } label: {
            Text(verbatim: title)
                .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("blockingapps.\(id)")
    }
}
