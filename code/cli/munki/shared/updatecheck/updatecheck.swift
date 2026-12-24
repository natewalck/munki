//
//  updatecheck.swift
//  munki
//
//  Created by Greg Neagle on 8/26/24.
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

/// Download display icons for optional installs and active installs/removals
func downloadIconsForActiveItems(_ installInfo: PlistDict) {
    var itemList = [PlistDict]()
    for key in ["optional_installs", "managed_installs", "removals", "problem_items"] {
        itemList += installInfo[key] as? [PlistDict] ?? []
    }
    if let stagedOSInstallerInfo = getStagedOSInstallerInfo() {
        itemList.append(stagedOSInstallerInfo)
    }
    downloadIcons(itemList)
}

/// clean up cache dir
/// remove any item in the cache that isn't scheduled to be used for
/// an install or removal
/// this could happen if an item is downloaded on one updatecheck run,
/// but later removed from the manifest before it is installed or removed
/// -- so the cached item is no longer needed.
func cleanUpDownloadCache(_ installInfo: PlistDict) {
    let managedInstalls = installInfo["managed_installs"] as? [PlistDict] ?? []
    let removals = installInfo["removals"] as? [PlistDict] ?? []
    let problemItems = installInfo["problem_items"] as? [PlistDict] ?? []
    let optionalInstalls = installInfo["optional_installs"] as? [PlistDict] ?? []
    var keepList = managedInstalls.map {
        $0["installer_item"] as? String ?? ""
    }
    keepList += removals.map {
        $0["uninstaller_item"] as? String ?? ""
    }.filter {
        !$0.isEmpty
    }
    // Don't delete problem item partial downloads
    keepList += problemItems.map {
        $0["installer_item"] as? String ?? ""
    }.filter {
        !$0.isEmpty
    }
    // Don't delete optional installs that are designated as precache
    keepList += optionalInstalls.filter {
        $0["precache"] as? Bool ?? false
    }.map {
        baseName($0["installer_item_location"] as? String ?? "")
    }.filter {
        !$0.isEmpty
    }

    let cacheDir = managedInstallsDir(subpath: "Cache")
    if let cacheNames = try? FileManager.default.contentsOfDirectory(atPath: cacheDir) {
        for item in cacheNames {
            let fullPath = (cacheDir as NSString).appendingPathComponent(item)
            if item.hasSuffix(".download") {
                // we have a partial download here
                let simpleName = (item as NSString).deletingPathExtension
                if cacheNames.contains(simpleName) {
                    // we have a partial and a full download
                    // for the same item. (This shouldn't happen.)
                    // remove the partial download.
                    display.detail("Removing partial download \(item) from cache")
                    try? FileManager.default.removeItem(atPath: fullPath)
                } else if !keepList.contains(simpleName) {
                    // abandoned partial download
                    display.detail("Removing partial download \(item) from cache")
                    try? FileManager.default.removeItem(atPath: fullPath)
                }
            } else if !keepList.contains(item) {
                display.detail("Removing \(item) from cache")
                try? FileManager.default.removeItem(atPath: fullPath)
            }
        }
    }
}

/// processes the LocalOnlyManifest if defined and present
func processLocalOnlyManifest(catalogList: [String], installInfo: inout PlistDict) async throws {
    guard let localOnlyManifestName = stringPref("LocalOnlyManifest"),
          !localOnlyManifestName.isEmpty,
          !catalogList.isEmpty
    else {
        return
    }

    // if the manifest already exists, the name is being reused
    if Manifests.shared.list().contains(localOnlyManifestName) {
        display.error("LocalOnlyManifest \(localOnlyManifestName) has the same name as an existing manifest, skipping...")
        return
    }

    let localOnlyManifestPath = managedInstallsDir(
        subpath: "manifests/" + localOnlyManifestName
    )
    if !pathExists(localOnlyManifestPath) {
        display.debug1("LocalOnlyManifest \(localOnlyManifestName) is defined but is not present. Skipping.")
        return
    }
    guard var localOnlyManifest = manifestData(localOnlyManifestPath) else {
        display.error("Could not get manifest data from \(localOnlyManifestPath)")
        return
    }
    Manifests.shared.set(localOnlyManifestName, path: localOnlyManifestPath)

    // Finally ready to actually process it!
    display.detail("**Processing local-only manifest**")
    // remove catalogs, included_manifests, and conditional_items if present
    for key in ["catalogs", "included_manifests", "conditional_items"] {
        if localOnlyManifest[key] != nil {
            display.warning("Local-only manifest \(localOnlyManifestName) contains section '\(key)`. Ignoring.")
            localOnlyManifest[key] = nil
        }
    }
    for key in ["managed_installs", "managed_uninstalls", "managed_updates", "optional_installs", "optional_uninstalls", "default_installs", "featured_items"] {
        display.info("Processing \(key) in \(localOnlyManifestName)")
        let sectionManifest = localOnlyManifest
        try await processWithParallelDownloads(installInfo: &installInfo) { installInfo, downloads in
            try await processManifest(
                sectionManifest,
                forKey: key,
                installInfo: &installInfo,
                parentCatalogs: catalogList,
                manifestName: "LocalOnlyManifest \(localOnlyManifestName)",
                downloads: downloads
            )
        }
        if stopRequested() {
            return
        }
    }
}

/// processes the SelfServeManifest if present
func processSelfServeManifest(mainManifest: PlistDict, mainManifestName: String, installInfo: inout PlistDict) async throws {
    guard let parentCatalogs = mainManifest["catalogs"] as? [String] else {
        display.error("Primary manifest has no catalogs")
        return
    }

    // copy user-writable selfservice manifest if present
    updateSelfServeManifest()

    // process any default installs (adding to selfservice as needed)
    try await processManifest(
        mainManifest,
        forKey: "default_installs",
        installInfo: &installInfo,
        manifestName: mainManifestName
    )

    let selfServeManifestPath = selfServiceManifestPath()
    if !pathExists(selfServeManifestPath) {
        // nothing to do!
        return
    }
    guard let selfServeManifest = manifestData(selfServeManifestPath) else {
        display.error("Selfserve manifest cannot be read!")
        return
    }

    display.detail("**Processing self-serve choices**")
    if var installs = selfServeManifest["managed_installs"] as? [String],
       !installs.isEmpty
    {
        // build list of items in the optional_installs list
        // that have not exceeded available seats
        // and don't have notes (indicating why they can't be installed)
        let installInfoOptionalInstalls = installInfo["optional_installs"] as? [PlistDict] ?? []
        let availableOptionalInstalls = installInfoOptionalInstalls.filter {
            $0["note"] == nil && ($0["licensed_seats_available"] as? Bool ?? true)
        }.map {
            $0["name"] as? String ?? ""
        }.filter {
            !$0.isEmpty
        }
        installs = installs.filter {
            availableOptionalInstalls.contains($0)
        }
        try await processWithParallelDownloads(installInfo: &installInfo) { installInfo, downloads in
            for item in installs {
                _ = await processInstall(
                    item,
                    catalogList: parentCatalogs,
                    installInfo: &installInfo,
                    isOptionalInstall: true,
                    downloads: downloads
                )
            }
        }
    }
    if let uninstalls = selfServeManifest["managed_uninstalls"] as? [String],
       !uninstalls.isEmpty
    {
        for item in uninstalls {
            _ = await processRemoval(
                item,
                catalogList: parentCatalogs,
                installInfo: &installInfo
            )
        }
    }

    // update optional_installs with install/removal info
    if var optionalInstalls = installInfo["optional_installs"] as? [PlistDict] {
        let managedInstalls = installInfo["managed_installs"] as? [PlistDict] ?? []
        let removals = installInfo["removals"] as? [PlistDict] ?? []
        for (index, item) in optionalInstalls.enumerated() {
            let installed = item["installed"] as? Bool ?? false
            if !installed, itemInInstallInfo(item, theList: managedInstalls) {
                optionalInstalls[index]["will_be_installed"] = true
            } else if installed, itemInInstallInfo(item, theList: removals) {
                optionalInstalls[index]["will_be_removed"] = true
            }
        }
        installInfo["optional_installs"] = optionalInstalls
    }

    // update optional_uninstalls with removal info
    if var optionalUninstalls = installInfo["optional_uninstalls"] as? [PlistDict] {
        let removals = installInfo["removals"] as? [PlistDict] ?? []
        for (index, item) in optionalUninstalls.enumerated() {
            let installed = item["installed"] as? Bool ?? false
            if installed, itemInInstallInfo(item, theList: removals) {
                optionalUninstalls[index]["will_be_removed"] = true
            }
        }
        installInfo["optional_uninstalls"] = optionalUninstalls
    }
}

enum UpdateCheckResult: Int {
    case checkDidntStart = -2
    case finishedWithErrors = -1
    case noUpdatesAvailable = 0
    case updatesAvailable = 1
}

/// The manifest an update check starts from
struct MainManifest {
    let name: String
    let contents: PlistDict
    let catalogs: [String]
}

/// Gets the manifest for this machine, or reads the one at localManifestPath.
/// Returns nil after displaying an error if there isn't a usable one.
private func getMainManifest(clientID: String?, localManifestPath: String?) -> MainManifest? {
    var path = ""
    var name = ""
    if let localManifestPath {
        path = localManifestPath
        name = pathBaseName(localManifestPath)
    } else {
        do {
            (path, name) = try getPrimaryManifest(alternateIdentifier: clientID)
        } catch {
            display.error("Could not retrieve managed install primary manifest: \(error.localizedDescription)")
            return nil
        }
    }
    return readMainManifest(path: path, name: name)
}

/// Reads a manifest and checks that it has catalogs.
/// Returns nil after displaying an error if it can't be used.
func readMainManifest(path: String, name: String) -> MainManifest? {
    guard let contents = manifestData(path) else {
        display.error("Could not get manifest data from main manifest \(path)")
        return nil
    }
    guard let catalogs = contents["catalogs"] as? [String],
          !catalogs.isEmpty
    else {
        display.error("Main manifest \(path) does not have a list of catalogs")
        return nil
    }
    return MainManifest(name: name, contents: contents, catalogs: catalogs)
}

/// Returns the installinfo record that an update check fills in
private func emptyInstallInfo() -> PlistDict {
    return [
        "featured_items": [String](),
        "managed_installs": [PlistDict](),
        "managed_updates": [String](),
        "optional_installs": [PlistDict](),
        "optional_uninstalls": [PlistDict](),
        "problem_items": [PlistDict](),
        "processed_installs": [String](),
        "processed_uninstalls": [String](),
        "removals": [PlistDict](),
    ]
}

/// Processes every section of the main manifest, and the LocalOnlyManifest.
/// Returns false if we were asked to stop before the end.
private func processSections(of manifest: MainManifest, installInfo: inout PlistDict) async throws -> Bool {
    // check managed_installs
    display.detail("**Checking for installs**")
    try await processSectionWithDownloads("managed_installs", of: manifest, installInfo: &installInfo)
    if stopRequested() {
        return false
    }

    if display.munkistatusoutput {
        // reset progress indicator and detail field
        munkiStatusMessage("Checking for additional changes...")
        munkiStatusPercent(-1)
        munkiStatusDetail("")
    }

    // check managed_uninstalls
    display.detail("**Checking for removals**")
    try await processSection("managed_uninstalls", of: manifest, installInfo: &installInfo)
    if stopRequested() {
        return false
    }

    // now check for implicit removals
    guard await processImplicitRemovals(catalogList: manifest.catalogs, installInfo: &installInfo) else {
        return false
    }

    // process managed_updates
    display.detail("**Checking for managed updates**")
    try await processSectionWithDownloads("managed_updates", of: manifest, installInfo: &installInfo)
    if stopRequested() {
        return false
    }

    // process LocalOnlyManifest (if defined and present)
    try await processLocalOnlyManifest(catalogList: manifest.catalogs, installInfo: &installInfo)
    if stopRequested() {
        return false
    }

    // build the lists for Managed Software Center. optional_uninstalls must come
    // before optional_installs so that processOptionalInstall can skip items
    // already in optional_uninstalls
    for section in ["optional_uninstalls", "optional_installs", "featured_items"] {
        try await processSection(section, of: manifest, installInfo: &installInfo)
        if stopRequested() {
            return false
        }
    }
    return true
}

/// Processes a section of the main manifest
private func processSection(
    _ section: String,
    of manifest: MainManifest,
    installInfo: inout PlistDict
) async throws {
    try await processManifest(
        manifest.contents,
        forKey: section,
        installInfo: &installInfo,
        manifestName: manifest.name
    )
}

/// Processes a section of the main manifest whose items may need to be downloaded
private func processSectionWithDownloads(
    _ section: String,
    of manifest: MainManifest,
    installInfo: inout PlistDict
) async throws {
    try await processWithParallelDownloads(installInfo: &installInfo) { installInfo, downloads in
        try await processManifest(
            manifest.contents,
            forKey: section,
            installInfo: &installInfo,
            manifestName: manifest.name,
            downloads: downloads
        )
    }
}

/// Removes autoremove items that are no longer in a manifest.
/// Returns false if we were asked to stop.
private func processImplicitRemovals(catalogList: [String], installInfo: inout PlistDict) async -> Bool {
    let autoremovalItems = getAutoRemovalItems(installInfo: installInfo, catalogList: catalogList)
    if autoremovalItems.isEmpty {
        return true
    }
    display.detail("**Checking for implicit removals**")
    for item in autoremovalItems {
        if stopRequested() {
            return false
        }
        _ = await processRemoval(item, catalogList: catalogList, installInfo: &installInfo)
    }
    return true
}

/// Returns the featured items that aren't available as optional installs
func featuredItemsNotInOptionalInstalls(_ installInfo: PlistDict) -> Set<String> {
    let featuredItems = installInfo["featured_items"] as? [String] ?? []
    let optionalInstalls = installInfo["optional_installs"] as? [PlistDict] ?? []
    return Set(featuredItems).subtracting(optionalInstalls.compactMap { $0["name"] as? String })
}

/// What an update check found out about the items to install and remove
struct CheckedItems {
    /// every managed install, with startosinstall items last
    let managedInstalls: [PlistDict]
    /// names of managed installs that are already installed
    let installedItems: [String]
    /// managed installs that are not installed, but have no installer item
    let problemItems: [PlistDict]
    /// every removal
    let removals: [PlistDict]
    /// names of removals that are already removed (or were never installed)
    let removedItems: [String]
    let hasStartOSInstallItems: Bool

    init(_ installInfo: PlistDict) {
        let installs = installInfo["managed_installs"] as? [PlistDict] ?? []
        installedItems = installs.filter {
            $0["installed"] as? Bool ?? false
        }.map {
            $0["name"] as? String ?? ""
        }
        problemItems = installs.filter {
            ($0["installed"] as? Bool ?? true) == false &&
                ($0["installer_item"] as? String ?? "").isEmpty
        }

        let isStartOSInstall = { (item: PlistDict) in
            item["install_type"] as? String == "startosinstall"
        }
        managedInstalls = installs.filter { !isStartOSInstall($0) } + installs.filter(isStartOSInstall)
        hasStartOSInstallItems = installs.contains(where: isStartOSInstall)

        removals = installInfo["removals"] as? [PlistDict] ?? []
        removedItems = removals.filter {
            ($0["installed"] as? Bool ?? true) == false
        }.map {
            $0["name"] as? String ?? ""
        }
    }

    /// managed installs that need action
    var itemsToInstall: [PlistDict] {
        managedInstalls.filter { $0["installer_item"] != nil }
    }

    /// removals that need action
    var itemsToRemove: [PlistDict] {
        removals.filter { $0["installed"] as? Bool ?? false }
    }
}

/// Reports what we found, then reduces the lists in installInfo to the items
/// that need action
private func reportAndFilterItems(in installInfo: inout PlistDict) {
    let items = CheckedItems(installInfo)

    // clean up any old managed_uninstalls in the SelfServeManifest
    cleanUpSelfServeManagedUninstalls(items.removals)

    if items.hasStartOSInstallItems {
        display.warning("There are startosinstall items in managed_installs. This type of install is no longer supported.")
    }

    // record detail before we throw it away...
    let report = Report.shared
    report.record(items.managedInstalls, to: "ManagedInstalls")
    report.record(items.installedItems, to: "InstalledItems")
    report.record(items.problemItems, to: "ProblemInstalls")
    report.record(items.removedItems, to: "RemovedItems")
    for (key, reportKey) in [
        ("processed_installs", "managed_installs_list"),
        ("processed_uninstalls", "managed_uninstalls_list"),
        ("managed_updates", "managed_updates_list"),
    ] {
        report.record(installInfo[key] as? [String] ?? [], to: reportKey)
    }

    installInfo["managed_installs"] = items.itemsToInstall
    installInfo["removals"] = items.itemsToRemove
    installInfo["problem_items"] = items.problemItems

    // record the filtered lists
    report.record(items.itemsToInstall, to: "ItemsToInstall")
    report.record(items.itemsToRemove, to: "ItemsToRemove")
}

/// Records the facts and the deployment decisions that this check was based on
private func reportConditionsAndDeployments(catalogs: [String]) async {
    // record info object for conditional item comparisons
    var conditions = await predicateInfoObject()
    conditions["applications"] = nil
    conditions["catalogs"] = catalogs
    Report.shared.record(conditions, to: "Conditions")

    // record what deployments decided for this machine
    let deployments = deploymentReportEntries()
    if !deployments.isEmpty {
        Report.shared.record(deployments, to: "Deployments")
    }
    if let override = currentDeployPercentOverride() {
        Report.shared.record(["value": override.value, "source": override.source], to: "DeployPercentOverride")
    }
}

/// Writes InstallInfo.plist, which has the metadata our installer needs,
/// unless what is there is already the same
func writeInstallInfo(_ installInfo: PlistDict, toFile path: String) throws {
    if pathExists(path) {
        var oldInstallInfo = PlistDict()
        do {
            oldInstallInfo = try readPlist(fromFile: path) as? PlistDict ?? PlistDict()
        } catch {
            display.error("Could not read InstallInfo.plist. Deleting...")
            try? FileManager.default.removeItem(atPath: path)
        }
        if (installInfo as NSDictionary).isEqual(to: oldInstallInfo as NSDictionary) {
            display.detail("No change in InstallInfo.")
            return
        }
    }
    try writePlist(installInfo, toFile: path)
}

/// Reports the pending items from an earlier run, for when we can't get new ones
private func reportItemsFromLastInstallInfo() {
    let installInfoPath = managedInstallsDir(subpath: "InstallInfo.plist")
    let lastInstallInfo = (try? readPlist(fromFile: installInfoPath)) as? PlistDict ?? PlistDict()
    Report.shared.record(lastInstallInfo["managed_installs"] as? [PlistDict] ?? [], to: "ItemsToInstall")
    Report.shared.record(lastInstallInfo["removals"] as? [PlistDict] ?? [], to: "ItemsToRemove")
}

/// Finds out what needs to be installed and removed, and writes it to InstallInfo.plist.
/// Returns false if we were asked to stop before the end.
private func updateInstallInfo(_ installInfo: inout PlistDict, from manifest: MainManifest) async throws -> Bool {
    guard try await processSections(of: manifest, installInfo: &installInfo) else {
        return false
    }

    for item in featuredItemsNotInOptionalInstalls(installInfo) {
        display.warning("\(item) is in the list of featured_items, but is not in the list of optional_installs. Will be ignored.")
    }

    // verify available license seats for optional installs
    if let optionalInstalls = installInfo["optional_installs"] as? [PlistDict],
       !optionalInstalls.isEmpty
    {
        installInfo["optional_installs"] = updateAvailableLicenseSeats(optionalInstalls)
    }

    // now process any self-serve choices
    try await processSelfServeManifest(
        mainManifest: manifest.contents, mainManifestName: manifest.name, installInfo: &installInfo
    )

    reportAndFilterItems(in: &installInfo)

    // download display icons for optional installs
    // and active installs/removals
    downloadIconsForActiveItems(installInfo)

    // get any custom client resources
    downloadClientResources()

    await reportConditionsAndDeployments(catalogs: manifest.catalogs)

    // Clean up some directories
    cleanUpCatalogs()
    cleanUpManifests()
    cleanUpDownloadCache(installInfo)

    try writeInstallInfo(installInfo, toFile: managedInstallsDir(subpath: "InstallInfo.plist"))
    return true
}

/// Checks for available new or updated managed software, downloading installer items if needed.
/// Returns UpdateCheckResult.
func checkForUpdates(clientID: String? = nil, localManifestPath: String? = nil) async throws -> UpdateCheckResult {
    // Auto-detect a Munki repo if one isn't defined in preferences
    autodetectRepoURLIfNeeded()

    await Report.shared.record(getMachineFacts(), to: "MachineInfo")
    logDeployPercentOverride()

    // initialize our Munki keychain if we are using custom certs or CAs
    let keychain = MunkiKeychain()
    // Swift may release an unused value early, which would remove the keychain
    // from the search list while we still need it
    defer { withExtendedLifetime(keychain) {} }
    // don't reuse connections that were opened before the keychain was available
    GurlSessions.shared.reset()

    if DisplayOptions.munkistatusoutput {
        munkiStatusActivate()
    }

    munkiLog("### Beginning managed software check ###")
    display.majorStatus("Checking for available updates...")
    if DisplayOptions.munkistatusoutput {
        munkiStatusPercent(-1)
        munkiStatusDetail("")
    }

    guard let mainManifest = getMainManifest(clientID: clientID, localManifestPath: localManifestPath) else {
        return .finishedWithErrors
    }

    if stopRequested() {
        return .noUpdatesAvailable
    }

    // stop precaching_agent if it's running
    stopPrecachingAgent()

    // prevent idle sleep only if we are on AC power
    let caffeinator = onACPower()
        ? Caffeinator(reason: "managedsoftwareupdate is checking for new software")
        : nil
    // Swift may release an unused value early, which would allow sleep again
    defer { withExtendedLifetime(caffeinator) {} }

    // remove any staged os installer info we have; we'll check and
    // recreate if still valid
    removeStagedOSInstallerInfo()

    // copy any user-approved low-data download overrides into place before we
    // process installs, so deferral decisions honour them for every item
    updateLowDataOverrides()

    var installInfo = emptyInstallInfo()
    var success = true
    do {
        guard try await updateInstallInfo(&installInfo, from: mainManifest) else {
            return .noUpdatesAvailable
        }
    } catch is ManifestError {
        // we had an error with a manifest
        // See if we have a valid InstallInfo from an earlier run
        success = false
        reportItemsFromLastInstallInfo()
    }

    Report.shared.save()
    munkiLog("###    End managed software check    ###")

    // start our precaching agent
    // note -- this must happen _after_ InstallInfo.plist gets written to disk.
    startPrecachingAgent()

    if !success {
        return .finishedWithErrors
    }
    let updateCount = ["managed_installs", "removals"].reduce(0) { count, key in
        count + (installInfo[key] as? [PlistDict] ?? []).count
    }
    return updateCount > 0 ? .updatesAvailable : .noUpdatesAvailable
}
