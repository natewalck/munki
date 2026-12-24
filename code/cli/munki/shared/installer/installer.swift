//
//  installer.swift
//  munki
//
//  Created by Greg Neagle on 8/5/24.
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

/// How to treat items that would disturb someone using the Mac
enum InstallMode {
    /// Process everything, ignoring 'unattended' state, blocking applications, and any need
    /// to logout or restart.
    /// This is for when we're at the loginwindow, or when called with the --force option.
    case everything
    /// Skip items that have blocking applications running and those that require a logout or restart.
    /// This is for when Managed Software Center triggers an install without logging out, and when
    /// the `--installonly` flag is given (without `--force`).
    case nondisruptive
    /// Skip everything `nondisruptive` does, and also items that aren't marked as unattended.
    /// This is for when `managedsoftwareupdate` is called with `--auto`.
    case unattended

    init(onlyUnattended: Bool, considerBlockingApps: Bool) {
        if onlyUnattended {
            self = .unattended
        } else {
            self = considerBlockingApps ? .nondisruptive : .everything
        }
    }
}

/// What came of installing or removing an item
struct InstallOutcome: Equatable {
    /// 0 if we succeeded
    var exitcode: Int
    var restartNeeded = false

    /// We couldn't, or didn't know how to, install or remove the item
    static let failed = InstallOutcome(exitcode: -99)
}

/// Why we're not going to install or remove an item now
struct SkipReason: Equatable {
    enum Severity {
        case debug, detail, info, warning
    }

    var severity: Severity
    var message: String

    func report() {
        switch severity {
        case .debug: display.debug1(message)
        case .detail: display.detail(message)
        case .info: display.info(message)
        case .warning: display.warning(message)
        }
    }
}

/// Is this a RestartAction that needs a restart?
private func isRestart(_ restartAction: String?) -> Bool {
    return ["RequireRestart", "RecommendRestart"].contains(restartAction)
}

/// Returns boolean to indicate if the item needs a restart after installation
func requiresRestartForInstall(_ item: PlistDict) -> Bool {
    return isRestart(item["RestartAction"] as? String)
}

/// Returns boolean to indicate if the item needs a restart after uninstalling
func requiresRestartForUninstall(_ item: PlistDict) -> Bool {
    return isRestart(item["RestartActionForUninstall"] as? String ?? item["RestartAction"] as? String)
}

/// Process an Apple package for install
func handleApplePackageInstall(pkginfo: PlistDict, itemPath: String, isUninstallPkg: Bool = false) async -> InstallOutcome {
    if pkginfo["suppress_bundle_relocation"] as? Bool ?? false {
        display.warning("Item has 'suppress_bundle_relocation' attribute. This feature is no longer supported.")
    }
    // get the relevant RestartRequired value from the pkginfo
    // (which may be different for install vs uninstall)
    let pkginfoRestartRequired = isUninstallPkg ? requiresRestartForUninstall(pkginfo) : requiresRestartForInstall(pkginfo)
    func addingRestart(to outcome: InstallOutcome) -> InstallOutcome {
        return InstallOutcome(
            exitcode: outcome.exitcode,
            restartNeeded: outcome.restartNeeded || pkginfoRestartRequired
        )
    }

    if hasValidDiskImageExt(itemPath) {
        let dmgName = (itemPath as NSString).lastPathComponent
        display.minorStatus("Mounting disk image \(dmgName)")
        guard let mountpoint = try? mountdmg(itemPath, skipVerification: true) else {
            let dmgPath = pkginfo["installer_item"] as? String ?? dmgName
            display.error("Could not mount disk image file \(dmgPath)")
            return .failed
        }
        defer {
            do {
                try unmountdmg(mountpoint)
            } catch {
                display.error(error.localizedDescription)
            }
        }

        if let pkgPath = pkginfo["package_path"] as? String,
           hasValidPackageExt(pkgPath)
        {
            // admin has specified the relative path of the pkg on the DMG
            // this is useful if there is more than one pkg on the DMG,
            // or the actual pkg is not at the root of the DMG
            let fullPkgPath = (mountpoint as NSString).appendingPathComponent(pkgPath)
            if pathExists(fullPkgPath) {
                return await addingRestart(to: install(fullPkgPath, options: pkginfo))
            } else {
                display.error("Did not find \(pkgPath) on disk image \(dmgName)")
                return .failed
            }
        } else {
            // no relative path to pkg on dmg, so just install first
            // pkg found at the root of the mountpoint
            // (hopefully there's only one)
            return await addingRestart(to: installFromDirectory(mountpoint, options: pkginfo))
        }
    } else if hasValidPackageExt(itemPath) {
        return await addingRestart(to: install(itemPath, options: pkginfo))
    }
    // we didn't find anything we know how to install
    munkiLog("Found nothing we know how to install in \(itemPath)")
    return .failed
}

/// Updates the entries for optional items to match what was just removed
func updateOptionalItems(_ items: [PlistDict], withRemovalResults results: [PlistDict]) -> [PlistDict] {
    return items.map { item in
        var item = item
        let name = item["name"] as? String ?? "<unknown>"
        for result in results where (result["name"] as? String ?? "<unknown>") == name {
            if (result["status"] as? Int ?? 0) != 0 {
                // a removal error occurred
                item["removal_error"] = true
            } else {
                // was just removed
                item["installed"] = false
            }
            item["will_be_removed"] = false
        }
        return item
    }
}

/// Updates the entries for optional items to match what was just installed
func updateOptionalItems(_ items: [PlistDict], withInstallResults results: [PlistDict]) -> [PlistDict] {
    return items.map { item in
        var item = item
        let name = item["name"] as? String ?? "<unknown>"
        let version = item["version_to_install"] as? String ?? ""
        for result in results
            where (result["name"] as? String ?? "<unknown>") == name &&
            (result["version"] as? String ?? "0") == version
        {
            if (result["status"] as? Int ?? 0) != 0 {
                item["install_error"] = true
            } else {
                // OnDemand items are never considered installed
                item["installed"] = !(item["OnDemand"] as? Bool ?? false)
                item["needs_update"] = false
            }
            item["will_be_installed"] = false
        }
        return item
    }
}

/// Shows how many items we're about to process in Managed Software Center
private func showItemCount(_ count: Int, action: String) {
    munkiStatusMessage(count == 1 ? "\(action) 1 item..." : "\(action) \(count) items...")
    munkiStatusDetail("")
}

/// Processes the removals in installInfo, and updates it with those that were skipped.
/// Returns true if a restart is needed.
private func performRemovals(in installInfo: inout PlistDict, mode: InstallMode) async -> Bool {
    guard let removals = installInfo["removals"] as? [PlistDict] else { return false }
    // filter list to items that need to be removed
    let removalList = removals.filter { $0["installed"] as? Bool ?? false }
    Report.shared.record(removalList, to: "ItemsToRemove")
    if removalList.isEmpty { return false }
    if display.munkistatusoutput {
        showItemCount(removalList.count, action: "Removing")
        // set indeterminate progress bar
        munkiStatusPercent(-1)
    }
    munkiLog("Processing removals")
    let (restartNeeded, skippedRemovals) = await processRemovals(removalList, mode: mode)
    // if any removals were skipped, record them for later
    installInfo["removals"] = skippedRemovals
    return restartNeeded
}

/// Processes the installs in installInfo, and updates it with those that were skipped.
/// Returns true if a restart is needed.
private func performInstalls(in installInfo: inout PlistDict, mode: InstallMode) async -> Bool {
    guard let managedInstalls = installInfo["managed_installs"] as? [PlistDict] else { return false }
    // filter list to items that need to be installed
    let installList = managedInstalls.filter { !($0["installed"] as? Bool ?? false) }
    Report.shared.record(installList, to: "ItemsToInstall")
    if installList.isEmpty { return false }
    if display.munkistatusoutput {
        showItemCount(installList.count, action: "Installing")
        munkiLog("Processing installs")
    }
    let (restartNeeded, skippedInstalls) = await processInstalls(installList, mode: mode)
    // if any installs were skipped record them for later
    installInfo["managed_installs"] = skippedInstalls
    return restartNeeded
}

/// Updates the optional items in installInfo with their new installation/removal status.
/// This is janky because it relies on stuff being recorded to the report
private func updateOptionalItems(in installInfo: inout PlistDict) {
    let removalResults = Report.shared.retrieve(key: "RemovalResults") as? [PlistDict] ?? []
    let installResults = Report.shared.retrieve(key: "InstallResults") as? [PlistDict] ?? []
    if let optionalInstalls = installInfo["optional_installs"] as? [PlistDict], !optionalInstalls.isEmpty {
        installInfo["optional_installs"] = updateOptionalItems(
            updateOptionalItems(optionalInstalls, withRemovalResults: removalResults),
            withInstallResults: installResults
        )
    }
    if let optionalUninstalls = installInfo["optional_uninstalls"] as? [PlistDict], !optionalUninstalls.isEmpty {
        installInfo["optional_uninstalls"] = updateOptionalItems(optionalUninstalls, withRemovalResults: removalResults)
    }
}

/// Runs the install/removal session.
///
/// Args:
/// onlyUnattended: Boolean. If true, only do unattended_(un)install pkgs.
/// considerBlockingApps: Boolean. If true, consider blocking apps when installing/removing
func doInstallsAndRemovals(
    onlyUnattended: Bool = false,
    considerBlockingApps: Bool = true
) async -> PostAction {
    let mode = InstallMode(onlyUnattended: onlyUnattended, considerBlockingApps: considerBlockingApps)
    var restartNeeded = false

    if mode == .unattended {
        munkiLog("### Beginning unattended installer session ###")
    } else {
        munkiLog("### Beginning managed installer session ###")
    }

    // no sleep assertion
    let caffeinator = Caffeinator(
        reason: "managedsoftwareupdate is installing software"
    )
    // Swift may release an unused value early, which would allow sleep again
    defer { withExtendedLifetime(caffeinator) {} }

    let installInfoPath = managedInstallsDir(subpath: "InstallInfo.plist")
    if pathExists(installInfoPath),
       var installInfo = try? readPlist(fromFile: installInfoPath) as? PlistDict
    {
        if pref("SuppressStopButtonOnInstall") as? Bool ?? false {
            if display.munkistatusoutput {
                munkiStatusHideStopButton()
            }
        }
        let removalsNeedRestart = await performRemovals(in: &installInfo, mode: mode)
        let installsNeedRestart = await performInstalls(in: &installInfo, mode: mode)
        restartNeeded = removalsNeedRestart || installsNeedRestart
        updateOptionalItems(in: &installInfo)
        // write updated installinfo back to disk to reflect current state
        do {
            try writePlist(installInfo, toFile: installInfoPath)
        } catch {
            display.warning("Could not write to \(installInfoPath)")
        }
    } else {
        munkiLog("Missing or invalid \(installInfoPath).")
    }
    if mode == .unattended {
        munkiLog("###    End unattended installer session    ###")
    } else {
        munkiLog("###    End managed installer session    ###")
    }
    Report.shared.save()

    return restartNeeded ? .restart : .none
}
