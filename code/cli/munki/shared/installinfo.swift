//
//  installinfo.swift
//  munki
//
//  Created by Greg Neagle on 8/31/24.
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

private let display = DisplayAndLog.main

/// The contents of InstallInfo.plist: what the last update check decided. AppleUpdates.plist
/// has the same form.
struct InstallInfo: PlistRecord {
    var plist: PlistDict

    init(_ plist: PlistDict) {
        self.plist = plist
    }

    var managedInstalls: [InstallInfoItem]? {
        get { records("managed_installs") }
        set { setRecords(newValue, for: "managed_installs") }
    }

    var removals: [InstallInfoItem]? {
        get { records("removals") }
        set { setRecords(newValue, for: "removals") }
    }

    var optionalInstalls: [InstallInfoItem]? {
        get { records("optional_installs") }
        set { setRecords(newValue, for: "optional_installs") }
    }

    var optionalUninstalls: [InstallInfoItem]? {
        get { records("optional_uninstalls") }
        set { setRecords(newValue, for: "optional_uninstalls") }
    }

    /// Items to install that we have no installer for
    var problemItems: [InstallInfoItem]? {
        get { records("problem_items") }
        set { setRecords(newValue, for: "problem_items") }
    }

    // MARK: names of items

    var featuredItems: [String] {
        get { strings("featured_items") ?? [] }
        set { plist["featured_items"] = newValue }
    }

    var managedUpdates: [String] {
        get { strings("managed_updates") ?? [] }
        set { plist["managed_updates"] = newValue }
    }

    var processedInstalls: [String] {
        get { strings("processed_installs") ?? [] }
        set { plist["processed_installs"] = newValue }
    }

    var processedUninstalls: [String] {
        get { strings("processed_uninstalls") ?? [] }
        set { plist["processed_uninstalls"] = newValue }
    }

    /// only in AppleUpdates.plist
    var appleUpdates: [InstallInfoItem]? { records("AppleUpdates") }
}

/// An item to install or remove, or an optional item. It has some keys of the item's pkginfo,
/// and others that the update check adds.
struct InstallInfoItem: PlistRecord {
    var plist: PlistDict

    init(_ plist: PlistDict) {
        self.plist = plist
    }

    var name: String? {
        get { string("name") }
        set { plist["name"] = newValue }
    }

    /// for messages
    var nameOrUnknown: String { name ?? "<unknown>" }
    /// for messages. An empty name counts as unknown.
    var visibleName: String { plist.getString(for: "name", fallback: "<unknown>") }
    /// The display name, or the name if there's none
    var visibleDisplayName: String { plist.getString(for: "display_name", fallback: visibleName) }

    var description: String? {
        get { string("description") }
        set { plist["description"] = newValue }
    }

    var versionToInstall: String? {
        get { string("version_to_install") }
        set { plist["version_to_install"] = newValue }
    }

    // MARK: status

    var installed: Bool {
        get { bool("installed") ?? false }
        set { plist["installed"] = newValue }
    }

    /// True only if we recorded that it isn't installed
    var isRecordedAsNotInstalled: Bool { bool("installed") == false }

    var installedVersion: String? {
        get { string("installed_version") }
        set { plist["installed_version"] = newValue }
    }

    var needsUpdate: Bool {
        get { bool("needs_update") ?? false }
        set { plist["needs_update"] = newValue }
    }

    /// There is an update, but it can't be installed now
    var updateAvailable: Bool {
        get { bool("update_available") ?? false }
        set { plist["update_available"] = newValue }
    }

    var willBeInstalled: Bool {
        get { bool("will_be_installed") ?? false }
        set { plist["will_be_installed"] = newValue }
    }

    var willBeRemoved: Bool {
        get { bool("will_be_removed") ?? false }
        set { plist["will_be_removed"] = newValue }
    }

    var uninstallable: Bool {
        get { bool("uninstallable") ?? false }
        set { plist["uninstallable"] = newValue }
    }

    /// Why it can't be installed, to show in MSC.app
    var note: String? {
        get { string("note") }
        set { plist["note"] = newValue }
    }

    /// Its download, or that of an item it requires, was put off on a low data connection
    var lowDataDeferred: Bool {
        get { bool("low_data_deferred") ?? false }
        set { plist["low_data_deferred"] = newValue }
    }

    var licensedSeatInfoAvailable: Bool {
        get { bool("licensed_seat_info_available") ?? false }
        set { plist["licensed_seat_info_available"] = newValue }
    }

    var licensedSeatsAvailable: Bool {
        get { bool("licensed_seats_available") ?? true }
        set { plist["licensed_seats_available"] = newValue }
    }

    var onDemand: Bool { bool("OnDemand") ?? false }

    var precache: Bool {
        get { bool("precache") ?? false }
        set { plist["precache"] = newValue }
    }

    var isAppleItem: Bool {
        get { bool("apple_item") ?? false }
        set { plist["apple_item"] = newValue }
    }

    // MARK: whether it can be processed now

    var unattendedInstall: Bool {
        get { bool("unattended_install") ?? false }
        set { plist["unattended_install"] = newValue }
    }

    var unattendedUninstall: Bool {
        get { bool("unattended_uninstall") ?? false }
        set { plist["unattended_uninstall"] = newValue }
    }

    var forceInstallAfterDate: Date? { plist["force_install_after_date"] as? Date }
    var restartAction: String? { string("RestartAction") }
    var restartActionForUninstall: String? { string("RestartActionForUninstall") }
    /// The names of the items this one requires or is an update for. Only lists count here.
    var prerequisites: [String] { (strings("requires") ?? []) + (strings("update_for") ?? []) }

    // MARK: installing

    /// in KB
    var installerItemSize: Int? {
        get { int("installer_item_size") }
        set { plist["installer_item_size"] = newValue }
    }

    /// in KB
    var installedSize: Int? {
        get { int("installed_size") }
        set { plist["installed_size"] = newValue }
    }

    /// The name of an installer that we have only a part of
    var partialInstallerItem: String? {
        get { string("partial_installer_item") }
        set { plist["partial_installer_item"] = newValue }
    }

    /// The installer's location in the repo. Only precache items have it.
    var installerItemLocation: String? { string("installer_item_location") }
    var installerType: String? { string("installer_type") }

    /// The name of the installer in Munki's cache
    var installerItem: String? {
        get { string("installer_item") }
        set { plist["installer_item"] = newValue }
    }

    var itemsToCopy: [ItemToCopy]? { records("items_to_copy") }
    /// The path of the package on its disk image
    var packagePath: String? { string("package_path") }
    var installerChoicesXML: [PlistDict]? { plist["installer_choices_xml"] as? [PlistDict] }
    var installerEnvironment: [String: String]? { plist["installer_environment"] as? [String: String] }
    var allowUntrusted: Bool { bool("allow_untrusted") ?? false }
    /// no longer supported
    var suppressBundleRelocation: Bool { bool("suppress_bundle_relocation") ?? false }

    var downloadKbytesPerSec: Int? {
        get { int("download_kbytes_per_sec") }
        set { plist["download_kbytes_per_sec"] = newValue }
    }

    // MARK: removing

    var uninstallMethod: String? {
        get { string("uninstall_method") }
        set { plist["uninstall_method"] = newValue }
    }

    /// The name of the uninstall package in Munki's cache
    var uninstallerItem: String? {
        get { string("uninstaller_item") }
        set { plist["uninstaller_item"] = newValue }
    }

    /// The receipts of the packages to remove
    var packages: [String]? {
        get { strings("packages") }
        set { plist["packages"] = newValue }
    }

    var itemsToRemove: [ItemToCopy]? { records("items_to_remove") }
}

/// Something to copy from a disk image, or to remove if it was copied before
struct ItemToCopy: PlistRecord {
    var plist: PlistDict

    init(_ plist: PlistDict) {
        self.plist = plist
    }

    var sourceItem: String? { string("source_item") }
    /// The directory to copy to
    var destinationPath: String? { string("destination_path") }
    /// The new name, or the full path if there's no destination path
    var destinationItem: String? { string("destination_item") }
    var user: String { string("user") ?? "root" }
    var group: String { string("group") ?? "admin" }
    /// as for chmod
    var mode: String { string("mode") ?? "o-w,go+rX" }
}

/// Gets info from InstallInfo.plist
func getInstallInfo() -> InstallInfo? {
    // TODO: there is at least one other similar function elsewhere; de-dup
    let installInfoPath = managedInstallsDir(subpath: "InstallInfo.plist")
    if pathExists(installInfoPath) {
        do {
            if let plist = try readPlist(fromFile: installInfoPath) as? PlistDict {
                return InstallInfo(plist)
            } else {
                display.error("\(installInfoPath) does not have the expected format")
            }
        } catch {
            display.error("Could not read \(installInfoPath): \(error.localizedDescription)")
        }
    } else {
        display.info("\(installInfoPath) does not exist")
    }
    return nil
}

/// Returns any available Apple updates
func getAppleUpdates() -> InstallInfo? {
    let installAppleUpdates = boolPref("InstallAppleSoftwareUpdates") ?? false
    let appleUpdatesOnly = boolPref("AppleSoftwareUpdatesOnly") ?? false
    let appleUpdatesFile = managedInstallsDir(subpath: "AppleUpdates.plist")
    if pathExists(appleUpdatesFile),
       installAppleUpdates || appleUpdatesOnly
    {
        do {
            if let plist = try readPlist(fromFile: appleUpdatesFile) as? PlistDict {
                return InstallInfo(plist)
            } else {
                display.error("\(appleUpdatesFile) does not have the expected format")
            }
        } catch {
            display.error("Could not read \(appleUpdatesFile): \(error.localizedDescription)")
        }
    }
    return nil
}

/// Return number of days we think macOS has been out-of-date
func macOSOutOfDateDays() -> Double {
    if !(boolPref("InstallAppleSoftwareUpdates") ?? false) {
        return 0
    }
    let appleUpdateHistoryPath = managedInstallsDir(subpath: "AppleUpdateHistory.plist")
    let appleUpdateHistory = (try? readPlist(fromFile: appleUpdateHistoryPath) as? PlistDict) ?? [:]
    let currentOSVersion = MunkiVersion(getOSVersion(onlyMajorMinor: false))
    let majorOSVersion = "\(ProcessInfo().operatingSystemVersion.majorVersion)."
    var macOSUpdates = [PlistDict]()
    for value in appleUpdateHistory.values {
        if let update = value as? PlistDict,
           let displayName = update["displayName"] as? String,
           displayName.hasPrefix("macOS "),
           update["version"] as? String != nil
        {
            macOSUpdates.append(update)
        }
    }
    // sort ascending by version
    macOSUpdates.sort {
        MunkiVersion($0["version"] as? String ?? "") < MunkiVersion($1["version"] as? String ?? "")
    }
    for update in macOSUpdates {
        if let version = update["version"] as? String,
           version.hasPrefix(majorOSVersion),
           let firstSeen = update["firstSeen"] as? Date,
           MunkiVersion(version) > currentOSVersion
        {
            // found a macOS update (but not _upgrade_) higher than what we are currently running
            // return the number of days it's been since that update was first seen
            return Date().timeIntervalSince(firstSeen) / (24 * 60 * 60)
        }
    }
    return 0
}

/// Returns age of the oldest pending update in days
func oldestPendingUpdateInDays() -> Double {
    let updateTrackingFile = managedInstallsDir(subpath: "UpdateNotificationTracking.plist")
    guard let pendingUpdates = try? readPlist(fromFile: updateTrackingFile) as? PlistDict else {
        return macOSOutOfDateDays()
    }
    let now = Date()
    var oldestDate = now
    // each key has an a dict as a value.
    // In this dict, a key is an update name,
    // and its value is the date it was first seen
    for category in pendingUpdates.keys {
        if let updates = pendingUpdates[category] as? [String: Date] {
            for name in updates.keys {
                if let thisDate = updates[name],
                   thisDate < oldestDate
                {
                    oldestDate = thisDate
                }
            }
        }
    }
    var oldestPendingUpdate: Double = 0
    if oldestDate < now {
        oldestPendingUpdate = Date().timeIntervalSince(oldestDate) / (24 * 60 * 60)
    }
    return max(oldestPendingUpdate, macOSOutOfDateDays())
}

struct PendingUpdateInfo {
    var pendingUpdateCount: Int
    var oldestUpdateDays: Double
    var forcedUpdateDueDate: Date?
}

/// Returns a dict with some data that
/// managedsoftwareupdate records at the end of a run
func getPendingUpdateInfo() -> PendingUpdateInfo {
    let installInfo = getInstallInfo()
    let managedInstalls = installInfo?.managedInstalls ?? []
    let removals = installInfo?.removals ?? []
    let appleUpdates = getAppleUpdates()?.appleUpdates ?? []

    // calculate earliest date a forced install (if any) is due
    var earliestForcedDate: Date? = nil
    for install in managedInstalls + appleUpdates {
        if var thisForceInstallDate = install.forceInstallAfterDate {
            thisForceInstallDate = subtractTZOffsetFromDate(thisForceInstallDate)
            if earliestForcedDate == nil {
                earliestForcedDate = thisForceInstallDate
            } else if let unwrappedEarliestForcedDate = earliestForcedDate,
                      thisForceInstallDate < unwrappedEarliestForcedDate
            {
                earliestForcedDate = thisForceInstallDate
            }
        }
    }

    return PendingUpdateInfo(
        pendingUpdateCount: managedInstalls.count + removals.count + appleUpdates.count,
        oldestUpdateDays: oldestPendingUpdateInDays(),
        forcedUpdateDueDate: earliestForcedDate
    )
}

/// Attempt to find the date Apple Updates were first seen since they can
/// appear and disappear from the list of available updates, which screws up
/// our tracking of pending updates that can trigger more aggressive update
/// notifications.
func getAppleUpdatesWithHistory() -> [String: Date] {
    let appleUpdateHistoryPath = managedInstallsDir(subpath: "AppleUpdateHistory.plist")
    let appleUpdates = getAppleUpdates()?.appleUpdates ?? []
    if appleUpdates.isEmpty {
        // nothing more to do
        return [String: Date]()
    }
    var appleUpdateHistory = (try? readPlist(fromFile: appleUpdateHistoryPath)) as? PlistDict ?? [:]
    var historyInfo = [String: Date]()
    var historyUpdated = false
    let now = Date()
    for item in appleUpdates {
        guard let productKey = item["productKey"] as? String,
              let name = item.name
        else {
            continue
        }
        if let historyItem = appleUpdateHistory[productKey] as? PlistDict {
            historyInfo[name] = historyItem["firstSeen"] as? Date ?? now
        } else {
            historyInfo[name] = now
            appleUpdateHistory[productKey] = [
                "firstSeen": now,
                "displayName": item["display_name"] as? String ?? "",
                "version": item.versionToInstall ?? "",
            ]
            historyUpdated = true
        }
    }
    if historyUpdated {
        do {
            try writePlist(appleUpdateHistory, toFile: appleUpdateHistoryPath)
        } catch {
            display.warning("Could not update \(appleUpdateHistoryPath): \(error.localizedDescription)")
        }
    }
    return historyInfo
}

/// Record the time each update first is made available. We can use this to
/// escalate our notifications if there are items that have been skipped a lot
func savePendingUpdateTimes() {
    let now = Date()
    let pendingUpdatesPath = managedInstallsDir(subpath: "UpdateNotificationTracking.plist")
    let installInfo = getInstallInfo()
    let managedInstalls = installInfo?.managedInstalls ?? []
    let installNames = managedInstalls.compactMap { $0.name }.filter { !$0.isEmpty }
    let removals = installInfo?.removals ?? []
    let removalNames = removals.compactMap { $0.name }.filter { !$0.isEmpty }
    let appleUpdates = getAppleUpdatesWithHistory()
    var stagedOSUpdateNames = [String]()
    if let stagedOSUpdate = getStagedOSInstallerInfo(),
       let updateName = stagedOSUpdate["name"] as? String
    {
        stagedOSUpdateNames = [updateName]
    }
    let updateNames = [
        "managed_installs": installNames,
        "removals": removalNames,
        "AppleUpdates": Array(appleUpdates.keys),
        "StagedOSUpdates": stagedOSUpdateNames,
    ]
    let priorPendingUpdates = (try? readPlist(fromFile: pendingUpdatesPath)) as? [String: [String: Date]] ?? [:]
    var currentPendingUpdates = [String: [String: Date]]()

    for key in updateNames.keys {
        currentPendingUpdates[key] = [String: Date]()
        for name in updateNames[key] ?? [] {
            if let priorCategory = priorPendingUpdates[key],
               let priorItemDate = priorCategory[name]
            {
                // copy the prior date from matching item
                currentPendingUpdates[key]?[name] = priorItemDate
            } else if key == "AppleUpdates" {
                currentPendingUpdates[key]?[name] = appleUpdates[name]
            } else {
                currentPendingUpdates[key]?[name] = now
            }
        }
    }
    do {
        try writePlist(currentPendingUpdates, toFile: pendingUpdatesPath)
    } catch {
        display.warning("Could not write \(pendingUpdatesPath): \(error.localizedDescription)")
    }
}

/// Prints info about available updates
func displayUpdateInfo() {
    ///
    /// Displays logout/restart info for item if present and also updates our report
    func displayAndRecordRestartInfo(_ item: InstallInfoItem, isRemoval: Bool = false) {
        let restartAction: String = if isRemoval, let restartActionForUninstall = item.restartActionForUninstall {
            restartActionForUninstall
        } else {
            item.restartAction ?? ""
        }
        if ["RequireRestart", "RecommendRestart"].contains(restartAction) {
            display.info("       *Restart required")
            Report.shared.record(true, to: "RestartRequired")
        }
        if restartAction == "RequireLogout" {
            display.info("       *Logout required")
            Report.shared.record(true, to: "LogoutRequired")
        }
        // Displays force install deadline if present
        if let forceInstallAfterDate = item.forceInstallAfterDate {
            // format string representation to not include timezone
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [
                .withFullDate,
                .withDashSeparatorInDate,
                .withTime,
                .withColonSeparatorInTime,
                .withSpaceBetweenDateAndTime,
            ]
            let formattedDate = formatter.string(from: forceInstallAfterDate)
            display.info("       *Must be installed by \(formattedDate)")
        }
    }

    let installInfo = getInstallInfo()
    let managedInstalls = installInfo?.managedInstalls ?? []
    let removals = installInfo?.removals ?? []
    if managedInstalls.isEmpty, removals.isEmpty {
        display.info("No changes to managed software are available.")
        return
    }
    if !managedInstalls.isEmpty {
        display.info("")
        display.info("The following items will be installed or upgraded:")
    }
    for item in managedInstalls {
        if let installerItem = item.installerItem,
           !installerItem.isEmpty
        {
            let name = item.name ?? "UNKNOWN"
            let version = item.versionToInstall ?? "UNKNOWN"
            display.info("    + \(name)-\(version)")
            if let description = item.description {
                display.info("        \(description)")
            }
            displayAndRecordRestartInfo(item)
        }
    }
    if !removals.isEmpty {
        display.info("The following items will be removed:")
    }
    for item in removals {
        if item.installed {
            let name = item.name ?? "UNKNOWN"
            display.info("    - \(name)")
            displayAndRecordRestartInfo(item, isRemoval: true)
        }
    }
}

enum ForceInstallStatus: Int {
    case none = 0 // no force installs are pending soon
    case soon = 1 // a force install will occur within FORCE_INSTALL_WARNING_HOURS
    case now = 2 // a force install is about to occur
    case logout = 3 // a force install is about to occur and requires logout
    case restart = 4 // a force install is about to occur and requires restart
}

/// Check installable packages and applicable Apple updates
/// for force install parameters.
///
/// This method modifies InstallInfo and/or AppleUpdates in one scenario:
/// It enables the unattended_install flag on all packages which need to be
/// force installed and do not have a RestartAction.
func forceInstallPackageCheck(infoDir: String = managedInstallsDir()) -> ForceInstallStatus {
    // This many hours before a force install deadline, start notifying the user.
    let FORCE_INSTALL_WARNING_HOURS = 4.0

    var result = ForceInstallStatus.none

    var installInfoTypes = [
        "InstallInfo.plist": "managed_installs",
    ]
    if boolPref("InstallAppleSoftwareUpdates") ?? false ||
        boolPref("AppleSoftwareUpdatesOnly") ?? false
    {
        installInfoTypes["AppleUpdates.plist"] = "AppleUpdates"
    }

    let now = Date()
    let nowPlusWarningHours = Date(timeIntervalSinceNow: FORCE_INSTALL_WARNING_HOURS * 3600)

    for (infoPlist, plistKey) in installInfoTypes {
        let infoPlistPath = (infoDir as NSString).appendingPathComponent(infoPlist)
        guard let plist = (try? readPlist(fromFile: infoPlistPath)) as? PlistDict else {
            continue
        }
        var installInfo = InstallInfo(plist)
        guard let installList: [InstallInfoItem] = installInfo.records(plistKey) else {
            continue
        }
        var updatedList = installList
        var writeback = false

        for (index, install) in installList.enumerated() {
            guard var forceInstallAfterDate = install.forceInstallAfterDate else {
                continue
            }
            forceInstallAfterDate = subtractTZOffsetFromDate(forceInstallAfterDate)
            let name = install.name ?? "UNKNOWN"
            display.debug1("Forced install for \(name) at \(forceInstallAfterDate)")
            if now >= forceInstallAfterDate {
                if result == .none {
                    result = .now
                }
                if let restartAction = install.restartAction {
                    if result == .now, restartAction == "RequireLogout" {
                        result = .logout
                    } else if result == .now || result == .logout,
                              ["RequireRestart", "RecommendRestart"].contains(restartAction)
                    {
                        result = .restart
                    }
                } else if !install.unattendedInstall {
                    display.debug1("Setting unattended install for \(name)")
                    updatedList[index].unattendedInstall = true
                    writeback = true
                }
            }
            if result == .none, nowPlusWarningHours >= forceInstallAfterDate {
                result = .soon
            }
        }
        if writeback {
            installInfo.setRecords(updatedList, for: plistKey)
            try? writePlist(installInfo.plist, toFile: infoPlistPath)
        }
    }
    return result
}
