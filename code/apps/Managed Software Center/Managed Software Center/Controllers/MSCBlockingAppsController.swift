//
//  MSCBlockingAppsController.swift
//  Managed Software Center
//
//  Created by Jordan Calhoun on 1/12/26.
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Cocoa
import SwiftUI
import UniformTypeIdentifiers

private struct AppToReopen {
    let path: String
    let arguments: [String]
}

private func recordLaunchArguments(
    _ arguments: [String],
    for appPaths: [String],
    in configurations: inout [String: [String]]
) -> [String] {
    var conflicts = [String]()
    for appPath in appPaths {
        if let existingArguments = configurations[appPath] {
            if existingArguments != arguments {
                conflicts.append(appPath)
            }
        } else {
            configurations[appPath] = arguments
        }
    }
    return conflicts
}

/// Controller that manages the blocking apps sheet UI.
/// Presents a sheet listing running applications that must be quit before updates can proceed.
class MSCBlockingAppsController: NSObject {
    // MARK: - Properties

    private weak var parentWindow: NSWindow?
    private var sheet: NSWindow?
    private var appsToQuit: [(displayName: String, path: String)] = []
    private var nonBlockedItemsPending = false
    private var model: BlockingAppsModel?
    private var monitorTimer: Timer?
    private var appsToCheck: [String] = []
    private var currentUser: String = ""

    private var closedApps: Set<String> = [] // paths of closed apps

    private var repoIcons: [String: String] = [:] // keyed by app name

    // Force quit tracking
    private let forceQuitDelay: TimeInterval = 5.0

    // Manual quit tracking - apps that cannot/should not be quit by us
    private var manualQuitAppPaths: Set<String> = [] // app paths that require manual quit

    // Custom quit script tracking - maps resolved app paths to their quit scripts
    private var appQuitScripts: [String: String] = [:]

    // Launch arguments for reopening apps, keyed by resolved app bundle path
    private var appLaunchArguments: [String: [String]] = [:]

    // Removal tracking - apps being removed shouldn't be reopened
    private var appsBeingRemovedPaths: Set<String> = [] // app paths being removed

    // Non-bundle executable tracking - executables that are not .app bundles
    private var nonBundleExecutablePaths: Set<String> = []

    // Reopen apps after update
    private var appsToReopenAfterUpdate: [AppToReopen] = []

    // MARK: - Initialization

    init(parentWindow: NSWindow) {
        self.parentWindow = parentWindow
        super.init()
    }

    // MARK: - Public Methods

    /// Presents an interactive sheet listing blocking applications so the user can close them.
    ///
    /// - Returns: `false` if blocking apps are running and user cancelled;
    ///            `true` if no blocking apps or all were closed,
    ///            `true` if user clicks "Update others"
    ///
    /// The sheet is dismissed automatically when all apps are closed or when the user cancels/ignores it.
    /// This method blocks further progress until the user has handled the apps or dismissed the sheet.
    func canContinueAfterPresentingBlockingAppsSheet() -> Bool {
        guard let mainWindow = parentWindow else {
            msc_debug_log("Could not get main window in canContinueAfterPresentingBlockingAppsSheet")
            return false
        }

        // Gather apps to check from update list
        appsToCheck = []
        manualQuitAppPaths = []
        appQuitScripts = [:]
        appLaunchArguments = [:]
        appsBeingRemovedPaths = []
        nonBundleExecutablePaths = []

        var running_apps: [BlockingAppInfo] = []
        for update_item in getUpdateList() {
            if let restartAction = update_item["effective_restart_action"] as? String {
                if restartAction.hasSuffix("Logout") || restartAction.hasSuffix("Restart") {
                    // user chose to skip items that require logout or restart
                    // so we should ignore these
                    continue
                }
            }
            let manualQuit = update_item["blocking_applications_manual_quit_only"] as? Bool ?? false
            let isBeingRemoved = update_item.status == .willBeRemoved
            let itemBlockingApps = blockingApplicationsForItem(update_item.my)
            if itemBlockingApps.count == 1 {
                // track the repo icons by app name in case we need them
                let appName = itemBlockingApps.first!
                repoIcons[appName] = update_item["icon"] as? String
            }

            appsToCheck += itemBlockingApps
            let runningBlockingApps = getRunningBlockingApps(itemBlockingApps)
            if runningBlockingApps.isEmpty {
                // this item has no blocking apps or none are running
                nonBlockedItemsPending = true
            } else {
                for app in runningBlockingApps where !running_apps.contains(where: {
                    $0.user == app.user && $0.pathname == app.pathname
                }) {
                    running_apps.append(app)
                }
            }

            // Track apps that require manual quit
            if manualQuit {
                for app in runningBlockingApps {
                    manualQuitAppPaths.insert(app.pathname)
                }
            }

            // Track apps that are being removed (shouldn't be reopened)
            if isBeingRemoved {
                for app in runningBlockingApps {
                    appsBeingRemovedPaths.insert(app.pathname)
                    msc_debug_log("App is being removed, won't reopen: \(app.pathname)")
                }
            }

            // Track custom quit scripts for blocking apps
            if let quitScript = update_item["blocking_applications_quit_script"] as? String {
                for app in runningBlockingApps {
                    appQuitScripts[app.pathname] = quitScript
                    msc_debug_log("Found blocking_applications_quit_script for \(app.pathname)")
                }
            }

            if let launchArgumentMappings = update_item["blocking_applications_with_launch_args"] as? [String: Any] {
                for appIdentifier in launchArgumentMappings.keys.sorted() {
                    guard let launchArguments = launchArgumentMappings[appIdentifier] as? [String] else {
                        msc_debug_log(
                            "Ignoring invalid blocking_applications_with_launch_args for \(appIdentifier)"
                        )
                        continue
                    }
                    let appPaths = Array(Set(
                        getRunningBlockingApps([appIdentifier]).map(\.pathname)
                            .filter { $0.hasSuffix(".app") }
                    )).sorted()
                    if appPaths.isEmpty {
                        msc_debug_log(
                            "Ignoring blocking_applications_with_launch_args for non-application blocker \(appIdentifier)"
                        )
                        continue
                    }
                    let configuredApps = appPaths.filter { appLaunchArguments[$0] == nil }
                    let conflicts = recordLaunchArguments(
                        launchArguments,
                        for: appPaths,
                        in: &appLaunchArguments
                    )
                    for appPath in configuredApps {
                        msc_debug_log("Found blocking_applications_with_launch_args for \(appPath)")
                    }
                    for appPath in conflicts {
                        msc_debug_log(
                            "Ignoring conflicting blocking_applications_with_launch_args for \(appPath)"
                        )
                    }
                }
            }
        }

        if running_apps.isEmpty {
            return true
        }

        guard let user = getconsoleuser() else {
            return false
        }
        currentUser = user

        let other_users_apps = running_apps
            .filter { $0.user != currentUser }
            .map(\.display_name)

        if !other_users_apps.isEmpty {
            showOtherUsersAlert(apps: other_users_apps, in: mainWindow)
            return false
        }

        // Get apps for current user only
        let my_apps = running_apps.filter { $0.user == currentUser }

        // Build a set of unique apps with their paths for icon lookup
        var uniqueApps = [(displayName: String, path: String)]()
        var seenPaths = Set<String>()
        for app in my_apps {
            let displayName = (app.display_name as NSString).deletingPathExtension
            if !displayName.isEmpty, !seenPaths.contains(app.pathname) {
                seenPaths.insert(app.pathname)
                var appPath = app.pathname
                if !appPath.isEmpty {
                    while !appPath.isEmpty, appPath != "/", !appPath.hasSuffix(".app") {
                        appPath = (appPath as NSString).deletingLastPathComponent
                    }
                    if !appPath.hasSuffix(".app") {
                        // this is a non-bundle executable; reset the path
                        appPath = app.pathname
                        nonBundleExecutablePaths.insert(appPath)
                    }
                }
                uniqueApps.append((displayName: displayName, path: appPath))

                if manualQuitAppPaths.contains(appPath) {
                    msc_debug_log("App requires manual quit: \(displayName) at \(appPath)")
                }
                if appsBeingRemovedPaths.contains(appPath) {
                    msc_debug_log("App is being removed: \(displayName) at \(appPath)")
                }
            }
        }

        appsToQuit = uniqueApps
        closedApps = []

        // Check if all blocking apps are being removed (uninstalled)
        // If so, we shouldn't offer to reopen them
        let allAppsBeingRemoved = !uniqueApps.isEmpty && uniqueApps.allSatisfy { app in
            !app.path.isEmpty && appsBeingRemovedPaths.contains(app.path)
        }

        // Create and configure the sheet
        let model = BlockingAppsModel(
            apps: uniqueApps.sorted {
                $0.displayName.lowercased() < $1.displayName.lowercased()
            }.map { app in
                BlockingAppsModel.App(
                    displayName: app.displayName,
                    path: app.path,
                    icon: icon(forAppAt: app.path),
                    state: manualQuitAppPaths.contains(app.path) ? .needsManualQuit : .running
                )
            },
            offersToReopen: !allAppsBeingRemoved,
            offersToUpdateOthers: pythonishBool(munkiPref("MSCOfferToUpdateOthers")),
            canUpdateOthers: nonBlockedItemsPending
        )
        model.perform = { [weak self] action in
            self?.handle(action)
        }
        self.model = model
        let sheetWindow = createSheet(model: model)

        sheet = sheetWindow

        // Track result
        var canContinue = false

        // Start monitoring for app closures
        startMonitoring(mainWindow: mainWindow)

        // Show the sheet and wait for it to complete
        mainWindow.beginSheet(sheetWindow) { [weak self] response in
            self?.monitorTimer?.invalidate()
            if response == .cancel {
                canContinue = false
            } else if response == .OK {
                canContinue = true
            }
            NSApp.stopModal()
            self?.wakeModalLoop()
        }

        // Run modal to block until sheet is dismissed
        NSApp.runModal(for: sheetWindow)
        monitorTimer?.invalidate()

        // Save apps to reopen if checkbox is checked, visible, and user didn't cancel
        // Exclude apps that are being removed as they won't exist after the update
        if canContinue, model.offersToReopen, model.reopensApps {
            appsToReopenAfterUpdate = closedApps.compactMap { appPath in
                guard !appsBeingRemovedPaths.contains(appPath),
                      !nonBundleExecutablePaths.contains(appPath)
                else { return nil }
                return AppToReopen(
                    path: appPath,
                    arguments: appLaunchArguments[appPath] ?? []
                )
            }
        } else {
            appsToReopenAfterUpdate = []
        }

        // Cleanup
        cleanup()

        return canContinue
    }

    // MARK: - Private Methods

    /// Shows an alert informing the user that there are blocking processes running as other users
    /// (which might include root)
    private func showOtherUsersAlert(apps: [String], in window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = MSCLocalizedString(
            "Applications in use by others",
            comment: "Other Users Blocking Apps Running title"
        )
        let formatString = MSCLocalizedString(
            "Other logged in users are using the following " +
                "applications. Try updating later when they are no longer " +
                "in use:\n\n%@",
            comment: "Other Users Blocking Apps Running detail"
        )
        alert.informativeText = String(
            format: formatString, Array(Set(apps)).joined(separator: "\n")
        )
        alert.addButton(withTitle: MSCLocalizedString("OK", comment: "OK button title"))
        alert.beginSheetModal(for: window)
    }

    /// Creates a sheet that lists blocking applications, and allows users to quit them
    private func createSheet(model: BlockingAppsModel) -> NSWindow {
        let sheetWindow = NSPanel(
            contentRect: .zero,
            styleMask: [.titled, .docModalWindow],
            backing: .buffered,
            defer: true
        )
        let contentView = NSHostingView(rootView: BlockingAppsSheet(model: model))
        sheetWindow.contentView = contentView
        sheetWindow.setContentSize(contentView.fittingSize)
        return sheetWindow
    }

    private func icon(forAppAt path: String) -> NSImage? {
        if !path.isEmpty {
            if FileManager.default.fileExists(atPath: path) {
                // grab icon from app bundle if possible
                return NSWorkspace.shared.icon(forFile: path)
            }
            // use the icon from the repo
            let appName = (path as NSString).lastPathComponent
            if let iconPath = repoIcons[appName] {
                let fullIconPath = NSString.path(withComponents: [html_dir(), iconPath])
                if let icon = NSImage(contentsOf: URL(fileURLWithPath: fullIconPath)) {
                    return icon
                }
            }
        }
        // if no icon, use generic icon
        let utType = path.hasSuffix(".app") ? UTType.applicationBundle : UTType.unixExecutable
        return NSWorkspace.shared.icon(for: utType)
    }

    private func handle(_ action: BlockingAppsModel.Action) {
        switch action {
        case .quitApps: quitApps()
        case .updateOthers: endSheet(returnCode: .OK)
        case .cancel: endSheet(returnCode: .cancel)
        case let .forceQuit(app): confirmForceQuit(of: app)
        }
    }

    private func endSheet(returnCode: NSApplication.ModalResponse) {
        guard let sheet, let parentWindow else { return }
        parentWindow.endSheet(sheet, returnCode: returnCode)
    }

    /// `stopModal` only takes effect once the modal loop has handled an event. Accessibility presses
    /// and our timer aren't events, so without this the sheet can stay open until the mouse moves.
    private func wakeModalLoop() {
        guard let event = NSEvent.otherEvent(
            with: .applicationDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 0,
            data1: 0,
            data2: 0
        ) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// Removes a closed app from the list of blocking apps and adds it to a list of closed apps
    private func moveAppToClosedApps(path: String) {
        guard closedApps.insert(path).inserted else { return }
        model?.apps.removeAll { $0.path == path }
        // we now have at least one item we can update
        model?.canUpdateOthers = true
    }

    private func startMonitoring(mainWindow: NSWindow) {
        let appsToCheckCopy = appsToCheck
        let currentUserCopy = currentUser

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self, weak mainWindow] timer in
            guard let self, mainWindow != nil else {
                timer.invalidate()
                return
            }
            // we add the timer to the main run loop below
            MainActor.assumeIsolated {
                self.checkRunningApps(appsToCheckCopy, user: currentUserCopy)
            }
        }

        // Add timer to common run loop modes so it fires during modal sessions
        RunLoop.main.add(timer, forMode: .common)
        monitorTimer = timer
    }

    /// Updates the sheet with which of the apps still run, and closes it if none do
    private func checkRunningApps(_ appsToCheck: [String], user: String) {
        let stillRunning = getRunningBlockingApps(appsToCheck)
        let myStillRunning = stillRunning.filter { $0.user == user }

        // Get the paths of still-running apps (extract the executable paths)
        var stillRunningPaths = Set<String>()
        for app in myStillRunning {
            let appPath = app.pathname
            if !appPath.isEmpty {
                stillRunningPaths.insert(appPath)
            }
        }

        msc_debug_log("Still running paths: \(stillRunningPaths)")
        msc_debug_log("Apps to quit paths: \(appsToQuit.map(\.path))")
        msc_debug_log("Already closed: \(closedApps)")

        // Helper function to check if any running process is part of an app bundle
        func isAppStillRunning(_ appBundlePath: String) -> Bool {
            // Check if any running process path contains this app bundle path
            // This handles nested .app bundles (e.g., Docker.app contains Docker Desktop.app)
            let bundlePrefix = appBundlePath + "/"
            for runningPath in stillRunningPaths {
                if runningPath.hasPrefix(bundlePrefix) || runningPath == appBundlePath {
                    return true
                }
            }
            return false
        }

        // Check for newly closed apps and move them to the closed section
        let now = Date()

        for app in appsToQuit {
            msc_debug_log("Checking app: \(app.displayName) path=\(app.path) isEmpty=\(app.path.isEmpty) isStillRunning=\(isAppStillRunning(app.path)) inClosedList=\(closedApps.contains(app.path))")
            if !app.path.isEmpty, !isAppStillRunning(app.path), !closedApps.contains(app.path) {
                msc_debug_log("Moving app to closed apps: \(app.displayName) at \(app.path)")
                moveAppToClosedApps(path: app.path)
            }
        }

        // Check if an app has exceeded the force quit delay and is still running
        for app in model?.apps ?? [] {
            if case let .quitting(quitTime) = app.state,
               now.timeIntervalSince(quitTime) >= forceQuitDelay
            {
                offerToForceQuit(app)
            }
        }

        if myStillRunning.isEmpty {
            // All apps have been closed
            monitorTimer?.invalidate()
            endSheet(returnCode: .OK)
        }
    }

    private func offerToForceQuit(_ app: BlockingAppsModel.App) {
        let isAllowed = pythonishBool(munkiPref("MSCOfferToForceQuitBlockingApps"))
        model?.setState(isAllowed ? .offeringForceQuit : .needsManualQuit, forPath: app.path)
    }

    /// Returns all running applications that match the given app bundle path.
    /// This handles nested .app bundles (e.g., Docker.app contains Docker Desktop.app)
    private func getRunningApps(forBundlePath appPath: String) -> [NSRunningApplication] {
        let bundlePrefix = appPath + "/"
        // NSRunningApplication.bundleURL.path always ends with a /
        // so build our comparison URL with a path ending with a /
        let bundleURL = URL(fileURLWithPath: bundlePrefix)

        // Find all running apps that match this bundle or are nested inside it
        return NSWorkspace.shared.runningApplications.filter { runningApp in
            guard let runningBundleURL = runningApp.bundleURL else { return false }
            let runningPath = runningBundleURL.path
            return runningBundleURL == bundleURL ||
                runningPath.hasPrefix(bundlePrefix)
        }
    }

    /// Finds all processes whose executable path exactly matches `executablePath`
    /// and sends them `signal`. Used for non-bundle executables (CLI tools, scripts)
    /// that do not appear in NSWorkspace.shared.runningApplications.
    private func terminateNonBundleProcess(at executablePath: String, signal: Int32 = SIGTERM) {
        let ps_out = exec("/bin/ps", args: ["-axo", "pid=,comm="])
        for line in ps_out.split(separator: "\n") {
            let parts = line.split(
                maxSplits: 1,
                omittingEmptySubsequences: true,
                whereSeparator: { " \t".contains($0) }
            )
            guard parts.count == 2 else { continue }
            let pidString = String(parts[0]).trimmingCharacters(in: .whitespaces)
            let comm = String(parts[1]).trimmingCharacters(in: .whitespaces)
            guard comm == executablePath, let pid = pid_t(pidString) else { continue }
            msc_debug_log("Sending signal \(signal) to PID \(pid) (\(executablePath))")
            kill(pid, signal)
        }
    }

    private func confirmForceQuit(of app: BlockingAppsModel.App) {
        guard let mainWindow = parentWindow else { return }

        // Show confirmation alert
        let alert = NSAlert()
        alert.messageText = MSCLocalizedString(
            "Force Quit Application?",
            comment: "Force Quit confirmation title"
        )
        let formatString = MSCLocalizedString(
            "Are you sure you want to force quit \"%@\"? Any unsaved changes may be lost.",
            comment: "Force Quit confirmation message"
        )
        alert.informativeText = String(format: formatString, app.displayName)
        alert.alertStyle = .warning
        alert.addButton(withTitle: MSCLocalizedString("Force Quit", comment: "Force Quit button title"))
        alert.addButton(withTitle: MSCLocalizedString("Cancel", comment: "Cancel button title/short action text"))

        alert.beginSheetModal(for: sheet ?? mainWindow) { [weak self] response in
            if response == .alertFirstButtonReturn {
                self?.performForceQuit(for: app.path)
            }
        }
    }

    private func performForceQuit(for appPath: String) {
        if nonBundleExecutablePaths.contains(appPath) {
            msc_debug_log("Force terminating non-bundle process at: \(appPath)")
            terminateNonBundleProcess(at: appPath, signal: SIGKILL)
        } else {
            let runningApps = getRunningApps(forBundlePath: appPath)
            msc_debug_log("Force terminating \(runningApps.count) app(s) for bundle: \(appPath)")
            for runningApp in runningApps {
                msc_debug_log("  - Force terminating: \(runningApp.bundleURL?.path ?? "unknown")")
                _ = runningApp.forceTerminate()
            }
        }

        // Show the spinner while we wait for it to close. The new time means that we don't
        // immediately offer to force quit it again.
        model?.setState(.quitting(since: Date()), forPath: appPath)
    }

    private func cleanup() {
        sheet = nil
        model = nil
        appsToQuit = []
        monitorTimer = nil
        appsToCheck = []
        closedApps = []
        manualQuitAppPaths = []
        appQuitScripts = [:]
        appsBeingRemovedPaths = []
        nonBundleExecutablePaths = []
        // Note: appsToReopenAfterUpdate is intentionally NOT cleared here
        // so the caller can access it after the sheet is dismissed
    }

    // MARK: - Public Methods for Reopening Apps

    /// Reopens all applications that were closed during the blocking apps sheet.
    /// Call this method after the update has completed.
    /// Clears the list of apps to reopen after attempting to open them.
    ///
    /// Apps are launched with staggered delays to allow the system to settle
    /// after package installations by `managedsoftwareupdate`.
    func reopenApps() {
        guard !appsToReopenAfterUpdate.isEmpty else { return }

        let apps = appsToReopenAfterUpdate
        appsToReopenAfterUpdate = []

        // Stagger app launches to give the system time to settle
        // after package installations.
        let initialDelay: TimeInterval = 2.0
        let staggerDelay: TimeInterval = 1.0

        for (index, app) in apps.enumerated() {
            let delay = initialDelay + (Double(index) * staggerDelay)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                config.arguments = app.arguments
                msc_debug_log("Reopening app in background: \(app.path)")
                NSWorkspace.shared.openApplication(
                    at: URL(fileURLWithPath: app.path),
                    configuration: config
                ) { @Sendable _, error in
                    if let error {
                        msc_debug_log(
                            "Failed to reopen app at \(app.path): \(error.localizedDescription)"
                        )
                    }
                }
            }
        }
    }

    /// Clears the list of apps to reopen without reopening them.
    func clearAppsToReopen() {
        appsToReopenAfterUpdate = []
    }

    // MARK: - Actions

    /// Begins attempts to quit the blocking apps
    private func quitApps() {
        model?.hasTriedToQuit = true

        for app in appsToQuit {
            guard !app.path.isEmpty else { continue }

            // Skip apps that require manual quit
            if manualQuitAppPaths.contains(app.path) {
                msc_debug_log("Skipping quit attempt for manual quit app: \(app.displayName)")
                continue
            }

            // Only quit apps that haven't been closed yet
            if !closedApps.contains(app.path) {
                model?.setState(.quitting(since: Date()), forPath: app.path)

                // Check for custom quit script
                if let quitScript = appQuitScripts[app.path] {
                    // Run the custom quit script instead of default termination
                    msc_debug_log("Running blocking_applications_quit_script for \(app.displayName)")
                    DispatchQueue.global(qos: .userInitiated).async {
                        let result = runEmbeddedScript(quitScript, scriptName: "blocking_applications_quit_script")
                        DispatchQueue.main.async {
                            if result.exitcode != 0 {
                                msc_debug_log("blocking_applications_quit_script for \(app.displayName) failed with exit code \(result.exitcode)")
                            } else {
                                msc_debug_log("blocking_applications_quit_script for \(app.displayName) completed successfully")
                            }
                        }
                    }
                } else if nonBundleExecutablePaths.contains(app.path) {
                    msc_debug_log("Terminating non-bundle process at: \(app.path)")
                    terminateNonBundleProcess(at: app.path)
                } else {
                    // Use default termination logic
                    let runningApps = getRunningApps(forBundlePath: app.path)

                    msc_debug_log("Terminating \(runningApps.count) app(s) for bundle: \(app.path)")
                    for runningApp in runningApps {
                        msc_debug_log("  - Terminating: \(runningApp.bundleURL?.path ?? "unknown")")
                        _ = runningApp.terminate()
                    }
                }
            }
        }
    }
}
