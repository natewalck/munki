//
//  installs.swift
//  munki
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

/// Looks for item prerequisites (requires and update_for) in the list of skipped items.
/// Returns a list of matches.
func itemPrereqsInSkippedItems(currentItem: InstallInfoItem, skippedItems: [InstallInfoItem]) -> [String] {
    var matchedPrereqs = [String]()
    if skippedItems.isEmpty {
        return matchedPrereqs
    }
    let name = currentItem.name ?? ""
    let version = currentItem["version"] as? String ?? ""
    display.debug1("Checking for skipped prerequisites for \(name)-\(version)")

    // get list of prerequisites for this item
    let prerequisites = currentItem.prerequisites
    if prerequisites.isEmpty {
        display.debug1("\(name)-\(version) has no prerequisites.")
        return matchedPrereqs
    }
    display.debug1("Prerequisites: \(prerequisites.joined(separator: ", "))")

    // the versions of the skipped items, by name
    var skippedVersions = [String: [String]]()
    for item in skippedItems {
        if let name = item.name {
            let version = item.versionToInstall ?? "0.0"
            let normalizedVersion = trimVersionString(version)
            display.debug1("Adding skipped item: \(name)-\(normalizedVersion)")
            skippedVersions[name, default: []].append(normalizedVersion)
        }
    }

    // now check prereqs against the skipped items
    for prereq in prerequisites {
        let (pName, pVersion) = nameAndVersion(prereq, onlySplitOnHyphens: true)
        display.debug1("Comparing \(pName)-\(pVersion) against skipped items")
        if let versionsForMatchedName = skippedVersions[pName] {
            if !pVersion.isEmpty {
                let trimmedVersion = trimVersionString(pVersion)
                if versionsForMatchedName.contains(trimmedVersion) {
                    matchedPrereqs.append(prereq)
                }
            } else {
                matchedPrereqs.append(prereq)
            }
        }
    }
    return matchedPrereqs
}

/// Returns the path in our cache where an installer item would be
private func cachedItemPath(_ installerItem: String) -> String {
    return (managedInstallsDir(subpath: "Cache") as NSString).appendingPathComponent(installerItem)
}

/// Copies the item's items_to_copy from its disk image. If it has none, there's nothing to do.
private func copyItems(_ item: InstallInfoItem, fromDmg dmgPath: String) async -> Int {
    guard let itemList = item.itemsToCopy else { return 0 }
    return await copyFromDmg(dmgPath: dmgPath, itemList: itemList)
}

/// Installs the item itself, without running its preinstall and postinstall scripts
private func installPayload(_ item: InstallInfoItem, installerType: String, installerItemPath: String) async -> InstallOutcome {
    switch installerType {
    case "pkg_install":
        return await handleApplePackageInstall(item, itemPath: installerItemPath)
    case "copy_from_dmg":
        let exitcode = await copyItems(item, fromDmg: installerItemPath)
        return InstallOutcome(
            exitcode: exitcode,
            restartNeeded: exitcode == 0 && item.itemsToCopy != nil && requiresRestartForInstall(item)
        )
    case "stage_os_installer":
        let exitcode = await copyItems(item, fromDmg: installerItemPath)
        if exitcode == 0, item.itemsToCopy != nil {
            recordStagedOSInstaller(item.plist)
        }
        return InstallOutcome(exitcode: exitcode)
    case "nopkg":
        return InstallOutcome(exitcode: 0, restartNeeded: requiresRestartForInstall(item))
    default:
        // unknown or no longer supported installer type
        let installerItem = item.installerItem ?? ""
        if ["appdmg", "apple_update_metadata", "startosinstall", "profile"].contains(installerType) ||
            installerType.hasPrefix("Adobe")
        {
            display.error("Installer type '\(installerType)' for \(installerItem) is no longer supported.")
        } else {
            display.error("Installer type '\(installerType)' for \(installerItem) is an unknown installer type.")
        }
        return .failed
    }
}

/// Attempt to install a single item from the installList
func installItem(_ item: InstallInfoItem) async -> InstallOutcome {
    let itemName = item.nameOrUnknown
    let installerType = item.installerType ?? "pkg_install"
    let installerItem = item.installerItem ?? ""
    let installerItemPath = cachedItemPath(installerItem)

    // if installer_type is not nopkg, ensure the payload exists
    if installerType != "nopkg" {
        if installerItem.isEmpty {
            display.error("Item \(installerItem) has no defined installer_item. Skipping.")
            return .failed
        }
        if !pathExists(installerItemPath) {
            // can't install, so we should stop. Since later items might
            // depend on this one, we shouldn't continue
            display.error("Installer item \(installerItem) was not found. Skipping.")
            return .failed
        }
    }

    if item["preinstall_script"] is String {
        let retcode = await runEmbeddedScript(name: "preinstall_script", pkginfo: item.plist)
        if retcode != 0 {
            // if preinstall_script fails, do not proceed
            return InstallOutcome(exitcode: retcode)
        }
    }

    let outcome = await installPayload(item, installerType: installerType, installerItemPath: installerItemPath)

    // if install succeeded, look for a postinstall_script to run
    if outcome.exitcode == 0, item["postinstall_script"] is String {
        let scriptexit = await runEmbeddedScript(name: "postinstall_script", pkginfo: item.plist)
        if scriptexit != 0 {
            // we won't consider postinstall script failures as fatal
            // since the item has been installed via package/disk image
            // but admin should be notified
            display.warning("Postinstall script for \(itemName) returned \(scriptexit)")
        }
    }
    return outcome
}

/// Returns the reason not to install an item now, or nil if we should install it
/// - Parameter hasBlockingApps: tests can replace this
func reasonToSkipInstall(
    of item: InstallInfoItem,
    mode: InstallMode,
    skippedInstalls: [InstallInfoItem],
    hasBlockingApps: (InstallInfoItem) -> Bool = { blockingApplicationsRunning($0.plist) }
) -> SkipReason? {
    let skipping = "Skipping install of \(item.visibleName) because"
    if item.installerType == "startosinstall" {
        return SkipReason(severity: .debug, message: "\(skipping) it's a startosinstall item, which is no longer supported.")
    }
    if mode == .unattended, !item.unattendedInstall {
        return SkipReason(severity: .detail, message: "\(skipping) it's not unattended, and we can only do unattended installs at this time.")
    }
    if mode != .everything {
        if hasBlockingApps(item) {
            return SkipReason(severity: .info, message: "\(skipping) blocking applications are running.")
        }
        let restartAction = item.restartAction ?? "None"
        if restartAction != "None" {
            return SkipReason(severity: .warning, message: "\(skipping) RestartAction is \(restartAction).")
        }
    }
    let skippedPrereqs = itemPrereqsInSkippedItems(currentItem: item, skippedItems: skippedInstalls)
    if !skippedPrereqs.isEmpty {
        // one or more prerequisite for this item was skipped or failed;
        // need to skip this item too
        let skipActionText = mode == .unattended ? "skipped" : "not installed"
        return SkipReason(severity: .detail, message: "\(skipping) these prerequisites were \(skipActionText): \(skippedPrereqs.joined(separator: ", "))")
    }
    return nil
}

/// Should we keep an item's installer in the cache after installing the item?
func shouldKeepInstaller(for item: InstallInfoItem, laterItems: some Sequence<InstallInfoItem>, skippedInstalls: [InstallInfoItem]) -> Bool {
    // The same installer might be used by more than one item, if there are multiple things
    // being installed with choicesXML files applied to a distribution package or
    // multiple packages being installed from a single DMG
    let installerItem = item.installerItem ?? ""
    func usesSameInstaller(_ otherItem: InstallInfoItem) -> Bool {
        return (otherItem.installerItem ?? "") == installerItem
    }
    if laterItems.contains(where: usesSameInstaller) || skippedInstalls.contains(where: usesSameInstaller) {
        return true
    }
    // keep precached OnDemand items in the cache indefinitely
    return item.precache && item.onDemand
}

/// Removes an item's installer from the cache, if it's still there
private func removeInstallerFromCache(for item: InstallInfoItem) {
    let installerItem = item.installerItem ?? ""
    if installerItem.isEmpty {
        // its path would be the cache itself
        return
    }
    let installerItemPath = cachedItemPath(installerItem)
    guard pathExists(installerItemPath) else { return }
    try? FileManager.default.removeItem(atPath: installerItemPath)
    if hasValidDiskImageExt(installerItemPath) {
        let shadowFile = installerItemPath + ".shadow"
        if pathExists(shadowFile) {
            try? FileManager.default.removeItem(atPath: shadowFile)
        }
    }
}

/// Installs the items in the list, in order, skipping those that `mode` says to skip and those
/// that need an item that was skipped or failed.
/// Returns whether a restart is needed, and the items that were skipped or failed.
/// - Parameter install: installs one item; tests can replace this
/// - Parameter recordResult: records one item's result; tests can replace this
func processInstalls(
    _ installList: [InstallInfoItem],
    mode: InstallMode,
    install: (InstallInfoItem) async -> InstallOutcome = installItem,
    recordResult: (PlistDict) -> Void = { Report.shared.add(dict: $0, to: "InstallResults") }
) async -> (restartNeeded: Bool, skipped: [InstallInfoItem]) {
    var restartNeeded = false
    var skippedInstalls = [InstallInfoItem]()
    for (index, item) in installList.enumerated() {
        if stopRequested() {
            break
        }
        // Keep track of when this particular install started.
        let startTime = Date()
        if let reason = reasonToSkipInstall(of: item, mode: mode, skippedInstalls: skippedInstalls) {
            reason.report()
            skippedInstalls.append(item)
            continue
        }
        let itemName = item.visibleName
        let displayName = item.visibleDisplayName
        let versionToInstall = item.versionToInstall ?? ""

        // Attempt actual install
        display.majorStatus("Installing \(displayName) (\(index + 1) of \(installList.count))")
        let outcome = await install(item)
        restartNeeded = restartNeeded || outcome.restartNeeded

        // if install was successful and this is a SelfService OnDemand install
        // remove the item from the SelfServeManifest's managed_installs
        if outcome.exitcode == 0, item.onDemand {
            removeFromSelfServeInstalls(itemName)
        }

        // log install success/failure
        let logMessage = "Install of \(displayName)-\(versionToInstall): "
        if outcome.exitcode == 0 {
            munkiLog(logMessage + "SUCCESSFUL", logFile: "Install.log")
        } else {
            // if we failed, add to skippedInstalls since later items might rely on this
            skippedInstalls.append(item)
            munkiLog(logMessage + "FAILED with return code: \(outcome.exitcode)", logFile: "Install.log")
        }

        recordResult([
            "display_name": displayName,
            "name": item.nameOrUnknown,
            "version": versionToInstall,
            "applesus": false,
            "status": outcome.exitcode,
            "time": Date(),
            // note, if a machine is put to sleep during the install this time may be inaccurate.
            "duration_seconds": Int(Date().timeIntervalSince(startTime)),
            "download_kbytes_per_sec": item.downloadKbytesPerSec ?? 0,
            "unattended": mode == .unattended,
        ])

        if outcome.exitcode == 0,
           !shouldKeepInstaller(for: item, laterItems: installList[(index + 1)...], skippedInstalls: skippedInstalls)
        {
            removeInstallerFromCache(for: item)
        }
    }
    return (restartNeeded, skippedInstalls)
}
