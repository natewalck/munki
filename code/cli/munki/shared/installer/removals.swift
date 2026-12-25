//
//  removals.swift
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

/// Removes filesystem items based on info in itemlist.
/// These items were typically installed via copy_from_dmg
/// This currently aborts and returns false on the first error;
/// might it make sense to try to continue and remove as much as we can?
func removeCopiedItems(_ itemList: [ItemToCopy]) -> Bool {
    if itemList.isEmpty {
        display.error("Nothing to remove!")
        return false
    }
    for item in itemList {
        var itemName = ""
        var destinationPath = ""
        if let destinationItem = item.destinationItem {
            itemName = (destinationItem as NSString).lastPathComponent
            destinationPath = (destinationItem as NSString).deletingLastPathComponent
        } else {
            itemName = item.sourceItem ?? ""
            itemName = (itemName as NSString).lastPathComponent
        }
        if itemName.isEmpty {
            display.error("Missing item name to remove.")
            return false
        }
        if destinationPath.isEmpty,
           let providedDestinationPath = item.destinationPath
        {
            destinationPath = providedDestinationPath
        }
        if destinationPath.isEmpty {
            display.error("Missing path for item to remove.")
            return false
        }
        let pathToRemove = (destinationPath as NSString).appendingPathComponent(itemName)
        if pathExists(pathToRemove) {
            display.minorStatus("Removing \(pathToRemove)")
            do {
                try FileManager.default.removeItem(atPath: pathToRemove)
            } catch let err as NSError {
                display.error("Removal error for \(pathToRemove): \(err.localizedDescription)")
                return false
            } catch {
                display.error("Removal error for \(pathToRemove): \(error)")
                return false
            }
        } else {
            // pathToRemove doesn't exist. note it, but not an error
            display.detail("Path \(pathToRemove) doesn't exist.")
        }
    }
    display.minorStatus("The software was successfully removed.")
    return true
}

/// Looks for items in the skipped_items that require or are update_for
/// the current item. Returns a list of matches.
func skippedItemsThatRequire(_ thisItem: InstallInfoItem, skippedItems: [InstallInfoItem]) -> [String] {
    var matchedSkippedItems = [String]()
    if skippedItems.isEmpty {
        return matchedSkippedItems
    }
    let thisItemName = thisItem.nameOrUnknown
    display.debug1("Checking for skipped items that require \(thisItemName)")
    for skippedItem in skippedItems {
        // get list of prerequisites for this skipped_item
        let prerequisites = skippedItem.prerequisites
        let skippedItemName = skippedItem.nameOrUnknown
        display.debug1("\(skippedItemName) has these prerequisites: \(prerequisites.joined(separator: ", "))")
        for prereq in prerequisites {
            let (prereqName, _) = nameAndVersion(prereq, onlySplitOnHyphens: true)
            if prereqName == thisItemName {
                matchedSkippedItems.append(skippedItemName)
            }
        }
    }
    return matchedSkippedItems
}

/// Removes the packages in the item's list of packages
private func removePackages(for item: InstallInfoItem, displayName: String) async -> Int {
    guard let packages = item.packages, !packages.isEmpty else {
        // error! no packages defined
        display.error("Uninstall of \(displayName) failed: no packages to remove.")
        return -99
    }
    if packages.count == 1 {
        munkiLog("Removing package: \(packages[0])")
    } else {
        munkiLog("Removing packages: \(packages.joined(separator: ", "))")
    }
    munkiLog("    Details in removepackages.log.")
    let retcode = await removePackages(packages)
    if retcode == 0 {
        munkiLog("Uninstall of \(displayName) was successful.")
    } else if retcode == -128 {
        display.error("Uninstall of \(displayName) was cancelled.")
    } else {
        display.error("Uninstall of \(displayName) failed.")
    }
    return retcode
}

/// Installs the item's uninstaller package, which removes the software
private func installUninstallPackage(for item: InstallInfoItem, itemName: String) async -> InstallOutcome {
    guard let uninstallerItem = item.uninstallerItem else {
        display.error("No uninstall item specified for \(itemName)")
        return .failed
    }
    let uninstallerItemPath = managedInstallsDir(subpath: "Cache/" + uninstallerItem)
    if !pathExists(uninstallerItemPath) {
        display.error("Uninstall package \(uninstallerItem) for \(itemName) was missing from the cache.")
        return .failed
    }
    return await handleApplePackageInstall(
        item, itemPath: uninstallerItemPath, isUninstallPkg: true
    )
}

/// Removes the item itself, without running its preuninstall and postuninstall scripts
private func removePayload(_ item: InstallInfoItem, uninstallMethod: String) async -> InstallOutcome {
    let itemName = item.visibleName
    let restartNeeded = requiresRestartForUninstall(item)
    switch uninstallMethod {
    case "removepackages":
        let displayName = item.visibleDisplayName
        let retcode = await removePackages(for: item, displayName: displayName)
        return InstallOutcome(exitcode: retcode, restartNeeded: retcode == 0 && restartNeeded)
    case "uninstall_package":
        return await installUninstallPackage(for: item, itemName: itemName)
    case "remove_copied_items":
        guard let itemsToRemove = item.itemsToRemove else {
            display.error("No valid 'items_to_remove' in pkginfo for \(itemName)")
            return .failed
        }
        return removeCopiedItems(itemsToRemove) ? InstallOutcome(exitcode: 0, restartNeeded: restartNeeded) : .failed
    case "uninstall_script":
        let retcode = await runEmbeddedScript(name: "uninstall_script", pkginfo: item.plist)
        return InstallOutcome(exitcode: retcode, restartNeeded: restartNeeded)
    default:
        if pathExists(uninstallMethod) {
            // it's a script or program to uninstall
            let retcode = await runScript(uninstallMethod, itemName: itemName, scriptName: "uninstall script")
            return InstallOutcome(exitcode: retcode, restartNeeded: restartNeeded)
        }
        if ["remove_app", "remove_profile"].contains(uninstallMethod) || uninstallMethod.hasPrefix("Adobe") {
            display.error("'\(uninstallMethod)' is no longer a supported uninstall method")
        } else {
            display.error("'\(uninstallMethod)' is not a valid uninstall method")
        }
        return .failed
    }
}

/// Attempts to uninstall a single item from the removalList
func uninstallItem(_ item: InstallInfoItem) async -> InstallOutcome {
    let itemName = item.visibleName

    // run preuninstall_script if it exists
    if item["preuninstall_script"] is String {
        let retcode = await runEmbeddedScript(name: "preuninstall_script", pkginfo: item.plist)
        if retcode != 0 {
            // if preuninstall_script fails, do not proceed
            return InstallOutcome(exitcode: retcode)
        }
    }

    guard let uninstallMethod = item.uninstallMethod else {
        display.error("\(itemName) has no defined uninstall_method")
        return .failed
    }
    let outcome = await removePayload(item, uninstallMethod: uninstallMethod)

    // run postuninstall_script if present and main uninstall_method was successful
    if outcome.exitcode == 0, item["postuninstall_script"] is String {
        let result = await runEmbeddedScript(name: "postuninstall_script", pkginfo: item.plist)
        if result != 0 {
            // we won't consider postuninstall script failures as fatal
            // since the item has been uninstalled
            // but admin should be notified
            display.warning("Postuninstall script for \(itemName) returned \(result)")
        }
    }
    return outcome
}

/// Returns the reason not to remove an item now, or nil if we should remove it
/// - Parameter hasBlockingApps: tests can replace this
func reasonToSkipRemoval(
    of item: InstallInfoItem,
    mode: InstallMode,
    skippedRemovals: [InstallInfoItem],
    hasBlockingApps: (InstallInfoItem) -> Bool = { blockingApplicationsRunning($0.plist) }
) -> SkipReason? {
    let skipping = "Skipping removal of \(item.visibleName) because"
    if mode == .unattended, !item.unattendedUninstall {
        return SkipReason(severity: .detail, message: "\(skipping) it's not unattended.")
    }
    if mode != .everything {
        if hasBlockingApps(item) {
            return SkipReason(severity: .info, message: "\(skipping) blocking applications are running.")
        }
        let restartKey = item.restartActionForUninstall != nil ? "RestartActionForUninstall" : "RestartAction"
        let restartAction = item.restartActionForUninstall ?? item.restartAction ?? "None"
        if restartAction != "None" {
            return SkipReason(severity: .warning, message: "\(skipping) \(restartKey) is \(restartAction).")
        }
    }
    let dependentSkippedItems = skippedItemsThatRequire(item, skippedItems: skippedRemovals)
    if !dependentSkippedItems.isEmpty {
        // one or more skipped items require this item, so we should
        // skip this one, too
        return SkipReason(severity: .detail, message: "\(skipping) these skipped items require it: \(dependentSkippedItems.joined(separator: ", "))")
    }
    return nil
}

/// Removes the items in the list, in order, skipping those that `mode` says to skip and those
/// that are needed by an item that was skipped or failed.
/// Returns whether a restart is needed, and the items that were skipped or failed.
/// - Parameter uninstall: removes one item; tests can replace this
/// - Parameter recordResult: records one item's result; tests can replace this
func processRemovals(
    _ removalList: [InstallInfoItem],
    mode: InstallMode,
    uninstall: (InstallInfoItem) async -> InstallOutcome = uninstallItem,
    recordResult: (PlistDict) -> Void = { Report.shared.add(dict: $0, to: "RemovalResults") }
) async -> (restartNeeded: Bool, skipped: [InstallInfoItem]) {
    var restartNeeded = false
    var skippedRemovals = [InstallInfoItem]()
    for (index, item) in removalList.enumerated() {
        if let reason = reasonToSkipRemoval(of: item, mode: mode, skippedRemovals: skippedRemovals) {
            reason.report()
            skippedRemovals.append(item)
            continue
        }
        if stopRequested() {
            break
        }
        let itemName = item.visibleName
        let displayName = item.visibleDisplayName
        if !item.installed {
            // not installed, so skip it (this shouldn't happen...)
            display.detail("Skipping removal of \(itemName) because does not seem to be installed.")
            continue
        }

        // now actually attempt to uninstall the item!
        display.majorStatus("Removing \(displayName) (\(index + 1) of \(removalList.count))")
        let outcome = await uninstall(item)
        restartNeeded = restartNeeded || outcome.restartNeeded

        // log removal success/failure
        if outcome.exitcode == 0 {
            munkiLog("Removal of \(displayName): SUCCESSFUL", logFile: "Install.log")
            removeFromSelfServeUninstalls(itemName)
        } else {
            munkiLog("Removal of \(displayName): FAILED with return code: \(outcome.exitcode)", logFile: "Install.log")
            // append failed removal to skippedRemovals so dependencies
            // aren't removed yet.
            skippedRemovals.append(item)
        }
        recordResult([
            "display_name": displayName,
            "name": itemName,
            "status": outcome.exitcode,
            "time": Date(),
            "unattended": mode == .unattended,
        ])
    }
    return (restartNeeded, skippedRemovals)
}
