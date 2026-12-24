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
func itemPrereqsInSkippedItems(currentItem: PlistDict, skippedItems: [PlistDict]) -> [String] {
    var matchedPrereqs = [String]()
    if skippedItems.isEmpty {
        return matchedPrereqs
    }
    let name = currentItem["name"] as? String ?? ""
    let version = currentItem["version"] as? String ?? ""
    display.debug1("Checking for skipped prerequisites for \(name)-\(version)")

    // get list of prerequisites for this item
    var prerequisites = currentItem["requires"] as? [String] ?? [String]()
    prerequisites += currentItem["update_for"] as? [String] ?? [String]()
    if prerequisites.isEmpty {
        display.debug1("\(name)-\(version) has no prerequisites.")
        return matchedPrereqs
    }
    display.debug1("Prerequisites: \(prerequisites.joined(separator: ", "))")

    // build a dictionary of names and versions of skipped items
    var skippedItemDict = PlistDict()
    for item in skippedItems {
        if let name = item["name"] as? String {
            let version = item["version_to_install"] as? String ?? "0.0"
            let normalizedVersion = trimVersionString(version)
            display.debug1("Adding skipped item: \(name)-\(normalizedVersion)")
            var versions = skippedItemDict[name] as? [String] ?? [String]()
            versions.append(normalizedVersion)
            skippedItemDict[name] = versions
        }
    }

    // now check prereqs against the skipped items
    for prereq in prerequisites {
        let (pName, pVersion) = nameAndVersion(prereq, onlySplitOnHyphens: true)
        display.debug1("Comparing \(pName)-\(pVersion) against skipped items")
        if let versionsForMatchedName = skippedItemDict[pName] as? [String] {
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
private func copyItems(_ item: PlistDict, fromDmg dmgPath: String) async -> Int {
    guard let itemList = item["items_to_copy"] as? [PlistDict] else { return 0 }
    return await copyFromDmg(dmgPath: dmgPath, itemList: itemList)
}

/// Installs the item itself, without running its preinstall and postinstall scripts
private func installPayload(_ item: PlistDict, installerType: String, installerItemPath: String) async -> InstallOutcome {
    switch installerType {
    case "pkg_install":
        return await handleApplePackageInstall(pkginfo: item, itemPath: installerItemPath)
    case "copy_from_dmg":
        let exitcode = await copyItems(item, fromDmg: installerItemPath)
        return InstallOutcome(
            exitcode: exitcode,
            restartNeeded: exitcode == 0 && item["items_to_copy"] is [PlistDict] && requiresRestartForInstall(item)
        )
    case "stage_os_installer":
        let exitcode = await copyItems(item, fromDmg: installerItemPath)
        if exitcode == 0, item["items_to_copy"] is [PlistDict] {
            recordStagedOSInstaller(item)
        }
        return InstallOutcome(exitcode: exitcode)
    case "nopkg":
        return InstallOutcome(exitcode: 0, restartNeeded: requiresRestartForInstall(item))
    default:
        // unknown or no longer supported installer type
        let installerItem = item["installer_item"] as? String ?? ""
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
func installItem(_ item: PlistDict) async -> InstallOutcome {
    let itemName = item["name"] as? String ?? "<unknown>"
    let installerType = item["installer_type"] as? String ?? "pkg_install"
    let installerItem = item["installer_item"] as? String ?? ""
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
        let retcode = await runEmbeddedScript(name: "preinstall_script", pkginfo: item)
        if retcode != 0 {
            // if preinstall_script fails, do not proceed
            return InstallOutcome(exitcode: retcode)
        }
    }

    let outcome = await installPayload(item, installerType: installerType, installerItemPath: installerItemPath)

    // if install succeeded, look for a postinstall_script to run
    if outcome.exitcode == 0, item["postinstall_script"] is String {
        let scriptexit = await runEmbeddedScript(name: "postinstall_script", pkginfo: item)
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
    of item: PlistDict,
    mode: InstallMode,
    skippedInstalls: [PlistDict],
    hasBlockingApps: (PlistDict) -> Bool = blockingApplicationsRunning
) -> SkipReason? {
    let skipping = "Skipping install of \(item.getString(for: "name", fallback: "<unknown>")) because"
    if item["installer_type"] as? String == "startosinstall" {
        return SkipReason(severity: .debug, message: "\(skipping) it's a startosinstall item, which is no longer supported.")
    }
    if mode == .unattended, !(item["unattended_install"] as? Bool ?? false) {
        return SkipReason(severity: .detail, message: "\(skipping) it's not unattended, and we can only do unattended installs at this time.")
    }
    if mode != .everything {
        if hasBlockingApps(item) {
            return SkipReason(severity: .info, message: "\(skipping) blocking applications are running.")
        }
        let restartAction = item["RestartAction"] as? String ?? "None"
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
func shouldKeepInstaller(for item: PlistDict, laterItems: some Sequence<PlistDict>, skippedInstalls: [PlistDict]) -> Bool {
    // The same installer might be used by more than one item, if there are multiple things
    // being installed with choicesXML files applied to a distribution package or
    // multiple packages being installed from a single DMG
    let installerItem = item["installer_item"] as? String ?? ""
    func usesSameInstaller(_ otherItem: PlistDict) -> Bool {
        return (otherItem["installer_item"] as? String ?? "") == installerItem
    }
    if laterItems.contains(where: usesSameInstaller) || skippedInstalls.contains(where: usesSameInstaller) {
        return true
    }
    // keep precached OnDemand items in the cache indefinitely
    return item["precache"] as? Bool ?? false && item["OnDemand"] as? Bool ?? false
}

/// Removes an item's installer from the cache, if it's still there
private func removeInstallerFromCache(for item: PlistDict) {
    let installerItem = item["installer_item"] as? String ?? ""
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
    _ installList: [PlistDict],
    mode: InstallMode,
    install: (PlistDict) async -> InstallOutcome = installItem,
    recordResult: (PlistDict) -> Void = { Report.shared.add(dict: $0, to: "InstallResults") }
) async -> (restartNeeded: Bool, skipped: [PlistDict]) {
    var restartNeeded = false
    var skippedInstalls = [PlistDict]()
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
        let itemName = item.getString(for: "name", fallback: "<unknown>")
        let displayName = item.getString(for: "display_name", fallback: itemName)
        let versionToInstall = item.getString(for: "version_to_install")

        // Attempt actual install
        display.majorStatus("Installing \(displayName) (\(index + 1) of \(installList.count))")
        let outcome = await install(item)
        restartNeeded = restartNeeded || outcome.restartNeeded

        // if install was successful and this is a SelfService OnDemand install
        // remove the item from the SelfServeManifest's managed_installs
        if outcome.exitcode == 0, item["OnDemand"] as? Bool ?? false {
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
            "name": item["name"] as? String ?? "<unknown>",
            "version": versionToInstall,
            "applesus": false,
            "status": outcome.exitcode,
            "time": Date(),
            // note, if a machine is put to sleep during the install this time may be inaccurate.
            "duration_seconds": Int(Date().timeIntervalSince(startTime)),
            "download_kbytes_per_sec": item["download_kbytes_per_sec"] as? Int ?? 0,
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
