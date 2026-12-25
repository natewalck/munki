//
//  catalogs.swift
//  munki
//
//  Created by Greg Neagle on 8/16/24.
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

/// a Singleton class to track catalog data
final class Catalogs: Sendable {
    static let shared = Catalogs()

    fileprivate typealias InstalledPkgs = (receipts: [String: String], analysis: InstalledPkgsAnalysis)

    private struct State {
        var db = [String: CatalogDB]() {
            didSet { installedPkgs = nil }
        }

        var installedPkgs: InstalledPkgs?
    }

    private let state = Locked(State())

    var db: [String: CatalogDB] {
        get { state.withLock { $0.db } }
        set { state.withLock { $0.db = newValue } }
    }

    /// the last result of analyzeInstalledPkgs(), and the receipts it was based on
    fileprivate var installedPkgs: InstalledPkgs? {
        get { state.withLock { $0.installedPkgs } }
        set { state.withLock { $0.installedPkgs = newValue } }
    }

    private init() {}

    func list() -> [String] {
        // returns a list of catalogs in our db
        return state.withLock { Array($0.db.keys) }
    }

    func set(_ key: String, to value: CatalogDB?) {
        state.withLock { $0.db[key] = value }
    }

    func get(_ key: String) -> CatalogDB? {
        return state.withLock { $0.db[key] }
    }
}

/// a Singleton class to track what deployments decided during this run
final class DeploymentRecords: Sendable {
    static let shared = DeploymentRecords()

    private struct State {
        var now = Date()
        var reportEntries = [String: PlistDict]()
        var commandLineDeployPercent: Int?
    }

    private let state = Locked(State())

    /// one time for the whole run, so a step can't open partway through
    var now: Date {
        get { state.withLock { $0.now } }
        set { state.withLock { $0.now = newValue } }
    }

    /// entries for the report's Deployments key, by item name and version
    var reportEntries: [String: PlistDict] {
        get { state.withLock { $0.reportEntries } }
        set { state.withLock { $0.reportEntries = newValue } }
    }

    /// --deploy-percent, for this run only
    var commandLineDeployPercent: Int? {
        get { state.withLock { $0.commandLineDeployPercent } }
        set { state.withLock { $0.commandLineDeployPercent = newValue } }
    }

    private init() {}

    func addReportEntry(_ entry: PlistDict, for key: String) {
        state.withLock { $0.reportEntries[key] = entry }
    }

    func reset() {
        state.value = State()
    }
}

/// Picks the deploy_percent override in effect, if any. --deploy-percent wins over the
/// preference, and a preference outside 1-100 is ignored. The values are passed in so this
/// stays a pure function that is easy to test.
func deployPercentOverride(commandLine: Int?, preference: Int?) -> (value: Int, source: String)? {
    if let commandLine {
        return (commandLine, "command_line")
    }
    if let preference, (1 ... 100).contains(preference) {
        return (preference, "preference")
    }
    return nil
}

/// Returns the deploy_percent override in effect for this run, if any
func currentDeployPercentOverride() -> (value: Int, source: String)? {
    return deployPercentOverride(
        commandLine: DeploymentRecords.shared.commandLineDeployPercent,
        preference: intPref("DeployPercentOverride")
    )
}

/// Logs the override in effect, once per run, along with a preference we're ignoring
func logDeployPercentOverride() {
    if let preference = intPref("DeployPercentOverride"), !(1 ... 100).contains(preference) {
        display.warning("Ignoring DeployPercentOverride preference of \(preference): it must be from 1 to 100")
    }
    if let override = currentDeployPercentOverride() {
        let source = override.source == "command_line" ? "--deploy-percent" : "DeployPercentOverride preference"
        display.info("deploy_percent overridden to \(override.value) by \(source)")
    }
}

/// Returns the identifier this machine's deploy_percent is based on
private func deployPercentIdentifier(machine: PlistDict) -> String? {
    let serial = machine["serial_number"] as? String
    if let identifier = deployPercentIdentifier(serial: serial, hardwareUUID: nil) {
        return identifier
    }
    // not a machine fact, so it stays out of reports. Tests can supply it there.
    return deployPercentIdentifier(serial: nil, hardwareUUID: machine["hardware_uuid"] as? String ?? hardwareUUID())
}

/// The deploy_percent fact for predicates: the machine's unsalted value, or the override
func deployPercentFact(machine: PlistDict) -> Int {
    return currentDeployPercentOverride()?.value ??
        machineDeployPercent(identifier: deployPercentIdentifier(machine: machine))
}

/// Returns the entries for the report's Deployments key
func deploymentReportEntries() -> [PlistDict] {
    let entries = DeploymentRecords.shared.reportEntries
    return entries.keys.sorted().compactMap { entries[$0] }
}

/// Checks an item's deployment for this machine. The rejection is nil if there's no deployment or
/// it includes this machine. The report entry is nil if there's no deployment or it's invalid,
/// since an invalid one has no percents to report.
func evaluateDeployment(
    _ item: PkgInfo,
    machine: PlistDict
) -> (rejection: String?, reportEntry: PlistDict?) {
    guard item["deployment"] != nil else {
        return (nil, nil)
    }
    let name = item.nameOrUnknown
    let version = item.versionOrUnknown
    let deployment: Deployment
    do {
        deployment = try Deployment(item["deployment"])
    } catch {
        display.error("\(name) \(version) has an invalid deployment: \(error)")
        return ("Rejected item \(name), version \(version) with an invalid deployment", nil)
    }
    let state = deployment.state(at: DeploymentRecords.shared.now, toRealDate: subtractTZOffsetFromDate)
    let packagePercent = currentDeployPercentOverride()?.value ??
        packageDeployPercent(identifier: deployPercentIdentifier(machine: machine), itemName: name)
    var reportEntry: PlistDict = [
        "name": name,
        "version": version,
        "package_deploy_percent": packagePercent,
        "current_deploy_percent": state.currentPercent,
        "eligible": true,
    ]
    reportEntry["next_step_date"] = state.nextIncreaseDate
    if packagePercent <= state.currentPercent {
        return (nil, reportEntry)
    }
    reportEntry["eligible"] = false
    var message = "Rejected item \(name), version \(version) with deployment: package_deploy_percent \(packagePercent) > current_deploy_percent \(state.currentPercent)"
    if let nextStep = state.nextStepDate {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        message += " (next step \(formatter.string(from: nextStep)))"
    }
    return (message, reportEntry)
}

/// The items in a catalog, with indexes to look them up quickly
struct CatalogDB {
    let items: [PkgInfo]
    /// positions in items, by name and then by version
    fileprivate(set) var named = [String: [String: [Int]]]()
    /// names of the items that are updates, by what they are an update_for
    fileprivate(set) var updaterNames = [String: [String]]()
    /// names of the items to remove if nothing needs them
    fileprivate(set) var autoremoveNames = [String]()
}

/// Indexes the items in a catalog
func makeCatalogDB(_ catalogItems: [PlistDict]) -> CatalogDB {
    var catalogDB = CatalogDB(items: catalogItems.map { PkgInfo($0) })
    for (index, item) in catalogDB.items.enumerated() {
        for target in item.updateFor {
            catalogDB.updaterNames[target, default: []].append(item.name ?? "")
        }
        if let itemName = item.name, !itemName.isEmpty, item.autoremove {
            catalogDB.autoremoveNames.append(itemName)
        }

        guard let itemName = item.name, let itemVersion = item.version else {
            display.warning("Bad pkginfo: \(item.plist)")
            continue
        }
        // normalize the version, and unicode normalize the name
        let version = trimVersionString(itemVersion)
        let name = (itemName as NSString).precomposedStringWithCanonicalMapping
        catalogDB.named[name, default: [:]][version, default: []].append(index)
    }
    catalogDB.updaterNames = catalogDB.updaterNames.mapValues(unique)
    catalogDB.autoremoveNames = unique(catalogDB.autoremoveNames)
    return catalogDB
}

/// Returns the names without duplicates, in their original order
private func unique(_ names: [String]) -> [String] {
    var seen = Set<String>()
    return names.filter { seen.insert($0).inserted }
}

/// Searches the catalogs in a list for all items matching a given name.
///
/// Returns:
///    list of pkginfo items; sorted with newest version first. No precedence
///    is given to catalog order.
func getAllItemsWithName(_ name: String, catalogList: [String]) -> [PkgInfo] {
    var itemList = [PkgInfo]()
    let itemName = nameAndVersion(name, onlySplitOnHyphens: true).0

    display.debug1("Looking for all items matching: \(name)")
    // PkgInfo is not hashable, so we compare encoded representations
    var addedItems = Set<Data>()
    for catalogName in catalogList {
        guard let catalogDB = Catalogs.shared.get(catalogName),
              let versionsDict = catalogDB.named[itemName]
        else {
            continue
        }
        for index in versionsDict.filter({ $0.key != "latest" }).values.joined() {
            let item = catalogDB.items[index]
            // an item that can't be encoded is really unlikely, but if it happens
            // we just don't add it
            guard let itemEncoded = try? plistToData(item.plist),
                  addedItems.insert(itemEncoded).inserted
            else {
                continue
            }
            display.debug1("Adding item \(itemName), version \(item.versionOrUnknown) from catalog \(catalogName)...")
            itemList.append(item)
        }
    }

    // sort itemList so latest is first
    itemList.sort {
        MunkiVersion($0.version ?? "") > MunkiVersion($1.version ?? "")
    }

    return itemList
}

/// Gets a list of items marked for automatic removal from the catalogs
/// in cataloglist. Filters those against items in the processed_installs
/// list, and managed_install list, which, together, should contain everything
/// that is supposed to be installed.
/// Then filters against the removals list, which contains all the removals
/// that have already been processed.
func getAutoRemovalItems(installInfo: InstallInfo, catalogList: [String]) -> [String] {
    let managedInstalls = installInfo.managedInstalls ?? []
    let processedNames = Set(installInfo.processedInstalls.map { nameAndVersion($0, onlySplitOnHyphens: true).0 })
        .union(managedInstalls.map { $0.name ?? "" })
        .union(installInfo.processedUninstalls)
    return catalogList
        .flatMap { Catalogs.shared.get($0)?.autoremoveNames ?? [] }
        .filter { !processedNames.contains($0) }
}

/// Looks for updates for a given manifest item that is either
/// installed or scheduled to be installed or removed. This handles not only
/// specific application updates, but also updates that aren't simply
/// later versions of the manifest item.
/// For example, AdobeCameraRaw might be an update for Adobe Photoshop, but
/// doesn't update the version of Adobe Photoshop.
/// Returns a list of item names that are updates for manifestItem.
func lookForUpdatesFor(_ manifestItem: String, catalogList: [String]) -> [String] {
    display.debug1("Looking for updates for: \(manifestItem)")
    let updateList = unique(catalogList.flatMap {
        Catalogs.shared.get($0)?.updaterNames[manifestItem] ?? []
    })

    if !updateList.isEmpty {
        display.debug1("Found \(updateList.count) update(s): \(updateList.joined(separator: ", "))")
    }

    return updateList
}

func lookForUpdatesForName(_ manifestname: String,
                           version: String,
                           catalogList: [String]) -> [String]
{
    // Looks for updates for a specific version of an item. Since these
    // can appear in manifests and pkginfo as item-version or item--version
    // we have to search twice.

    let nameAndVersion = "\(manifestname)-\(version)"
    let altNameAndVersion = "\(manifestname)--\(version)"
    var updateList = lookForUpdatesFor(nameAndVersion, catalogList: catalogList)
    updateList += lookForUpdatesFor(altNameAndVersion, catalogList: catalogList)

    // make sure the list has only unique items
    return unique(updateList)
}

/// Attempts to find the best match in itemDict for version
func bestVersionMatch(version: String, itemDict: [String: [String]]) -> String? {
    let versionComponents = version.components(separatedBy: ".")
    var precision = 1
    while precision <= versionComponents.count {
        let testVersion = versionComponents[0 ..< precision].joined(separator: ".")
        var matchNames = [String]()
        for (item, versions) in itemDict {
            for itemVersion in versions {
                if itemVersion.hasPrefix(testVersion),
                   !matchNames.contains(item)
                {
                    matchNames.append(item)
                }
            }
        }
        if matchNames.count == 1 {
            return matchNames[0]
        }
        precision += 1
    }
    return nil
}

/// What we know about installed items from their package receipts
struct InstalledPkgsAnalysis {
    /// the installed packages for each item name, including items that are only partly installed
    fileprivate(set) var receiptsForName = [String: [String]]()
    /// names of the items we think are installed
    fileprivate(set) var installedNames = Set<String>()
    /// names of the installed items that each installed package belongs to
    fileprivate(set) var pkgReferences = [String: [String]]()

    /// Records that an item is installed, and that its packages belong to it
    fileprivate mutating func addInstalledItem(_ name: String) {
        guard installedNames.insert(name).inserted else { return }
        for pkgid in receiptsForName[name] ?? [] {
            pkgReferences[pkgid, default: []].append(name)
        }
    }
}

/// Analyze catalog data and installed packages in an attempt to determine what is installed.
/// The result is kept until the catalogs or receipts change, since we may need it for each
/// item we remove.
func analyzeInstalledPkgs() async -> InstalledPkgsAnalysis {
    let installedPkgs = await getInstalledPackages()
    if let previous = Catalogs.shared.installedPkgs, previous.receipts == installedPkgs {
        return previous.analysis
    }
    let catalogItems = Catalogs.shared.list().sorted().flatMap { Catalogs.shared.get($0)?.items ?? [] }
    let analysis = analyzeInstalledPkgs(installedPkgs, catalogItems: catalogItems)
    Catalogs.shared.installedPkgs = (installedPkgs, analysis)
    return analysis
}

private func analyzeInstalledPkgs(
    _ installedPkgs: [String: String],
    catalogItems: [PkgInfo]
) -> InstalledPkgsAnalysis {
    // all receipts (pkgids) we know about, for each item name
    var pkgidsForName = [String: [String]]()
    // the versions of each receipt, by the names of the items that have it
    var namesForPkgid = [String: [String: [String]]]()
    for item in catalogItems {
        guard let name = item.name, let receipts = item.receipts else {
            continue
        }
        var pkgids = pkgidsForName[name] ?? []
        for receipt in receipts {
            guard let pkgid = receipt.packageid, let version = receipt.version else {
                continue
            }
            if namesForPkgid[pkgid]?[name] == nil {
                pkgids.append(pkgid)
            }
            namesForPkgid[pkgid, default: [:]][name, default: []].append(version)
        }
        pkgidsForName[name] = pkgids
    }

    var analysis = InstalledPkgsAnalysis()
    var partiallyInstalled = [String]()
    // how many wholly or partially installed items have each installed package
    var itemCounts = [String: Int]()
    for (name, pkgids) in pkgidsForName.sorted(by: { $0.key < $1.key }) {
        let foundPkgids = pkgids.filter { installedPkgs[$0] != nil }
        if !foundPkgids.isEmpty {
            analysis.receiptsForName[name] = foundPkgids
            foundPkgids.forEach { itemCounts[$0, default: 0] += 1 }
        }
        if foundPkgids.count == pkgids.count {
            // we found all receipts by pkgid on disk
            analysis.addInstalledItem(name)
        } else if !foundPkgids.isEmpty {
            // we found only some receipts for the item on disk
            partiallyInstalled.append(name)
        }
    }

    // we pay special attention to the items that seem partially installed.
    // we need to see if there are any packages that are unique to this item
    // if there aren't, then this item probably isn't installed, and we're
    // just finding receipts that are shared with other items.
    for name in partiallyInstalled {
        if (analysis.receiptsForName[name] ?? []).contains(where: { itemCounts[$0] == 1 }) {
            analysis.addInstalledItem(name)
        }
    }

    // look through all our installedpkgs, looking for ones that have not been
    // attached to any Munki names yet, and attempt to match them
    let matchedOrphans = installedPkgs.compactMap { pkgid, version -> String? in
        guard analysis.pkgReferences[pkgid] == nil, let names = namesForPkgid[pkgid] else { return nil }
        return bestVersionMatch(version: version, itemDict: names)
    }
    matchedOrphans.sorted().forEach { analysis.addInstalledItem($0) }

    return analysis
}

/// Searches the catalogs in list for an item matching the given name that
/// can be installed on the current hardware/OS (optionally skipping the
/// minimum OS check so we can return an item that requires a higher OS)
///
/// If no version is supplied, but the version is appended to the name
/// ('TextWrangler--2.3.0.0.0') that version is used.
/// If no version is given at all, the latest version is assumed.
/// Returns a pkginfo item, or nil.
func getItemDetail(
    _ itemName: String,
    catalogList: [String],
    version itemVersion: String = "",
    skipMinimumOSCheck: Bool = false,
    suppressWarnings: Bool = false
) async -> PkgInfo? {
    var rejectedItems = [String]()
    let machine = await getMachineFacts()

    // Returns a boolean to indicate if the current Munki version is high
    // enough to install this item. If not, also adds the failure reason to
    // the rejected_items list.
    func munkiVersionOK(_ item: PkgInfo) -> Bool {
        guard let name = item.name,
              let version = item.version,
              let munkiVersion = machine["munki_version"] as? String
        else {
            display.error("Unexpected error getting item name or version or getting Munki version")
            return false
        }
        if let minimumMunkiVersion = item.minimumMunkiVersion {
            display.debug1("Considering item \(name), version \(version) with minimum Munki version required: \(minimumMunkiVersion)")
            display.debug1("Our Munki version is \(munkiVersion)")
            if MunkiVersion(munkiVersion) < MunkiVersion(minimumMunkiVersion) {
                rejectedItems.append(
                    "Rejected item \(name), version \(version) with minimum Munki version required \(minimumMunkiVersion). Our Munki version is \(munkiVersion)."
                )
                return false
            }
        }
        return true
    }

    // Returns a boolean to indicate if the item is ok to install under
    // the current OS. If not, also adds the failure reason to the
    // rejected_items list. If skipMinimumOSCheck is true, skips the minimum os
    // version check.
    func osVersionOK(_ item: PkgInfo) -> Bool {
        guard let name = item.name,
              let version = item.version,
              let osVersion = machine["os_vers"] as? String
        else {
            display.error("Unexpected error getting item name or version or getting OS version")
            return false
        }
        // Is the current OS version >= minimum_os_version for the item?
        if !skipMinimumOSCheck,
           let minimumOSVersion = item.minimumOSVersion,
           !minimumOSVersion.isEmpty
        {
            display.debug1("Considering item \(name), version \(version) with minimum os version required \(minimumOSVersion)")
            display.debug1("Our OS version is \(osVersion)")
            if MunkiVersion(osVersion) < MunkiVersion(minimumOSVersion) {
                rejectedItems.append(
                    "Rejected item \(name), version \(version) with minimum os version required \(minimumOSVersion). Our OS version is \(osVersion)."
                )
                return false
            }
        }
        // current OS version <= maximum_os_version?
        if let maximumOSVersion = item.maximumOSVersion,
           !maximumOSVersion.isEmpty
        {
            display.debug1("Considering item \(name), version \(version) with maximum os version required \(maximumOSVersion)")
            display.debug1("Our OS version is \(osVersion)")
            if MunkiVersion(osVersion) > MunkiVersion(maximumOSVersion) {
                rejectedItems.append(
                    "Rejected item \(name), version \(version) with maximum os version required \(maximumOSVersion). Our OS version is \(osVersion)."
                )
                return false
            }
        }
        return true
    }

    // Returns a boolean to indicate if the item is ok to install under
    // the current CPU architecture. If not, also adds the failure reason to
    // the rejected_items list.
    func cpuArchOK(_ item: PkgInfo) -> Bool {
        guard let name = item.name,
              let version = item.version,
              let currentArch = machine["arch"] as? String
        else {
            display.error("Unexpected error getting item name or version or getting machine architecture")
            return false
        }
        if let supportedArchitectures = item.supportedArchitectures,
           !supportedArchitectures.isEmpty
        {
            display.debug1("Considering item \(name), version \(version) with supported architectures: \(supportedArchitectures)")
            display.debug1("Our architecture is \(currentArch)")
            if supportedArchitectures.contains(currentArch) {
                return true
            }
            if supportedArchitectures.contains("x86_64"),
               currentArch == "i386",
               machine["x86_64_capable"] as? Bool ?? false
            {
                return true
            }
            // we didn't find a supported architecture that
            // matches this machine
            rejectedItems.append(
                "Rejected item \(name), version \(version) with supported architectures \(supportedArchitectures). Our architecture is \(currentArch)."
            )
            return false
        }
        return true
    }

    // Returns a boolean to indicate if an installable_condition predicate
    // in the current item passes. If not, also adds the failure reason to
    // the rejected_items list.
    func installableConditionOK(_ item: PkgInfo) async -> Bool {
        guard let name = item.name,
              let version = item.version
        else {
            display.error("Unexpected error getting item name or version")
            return false
        }
        if let installableCondition = item.installableCondition {
            let infoObject = await predicateInfoObject()
            if !predicateEvaluatesAsTrue(installableCondition, infoObject: infoObject) {
                rejectedItems.append(
                    "Rejected item \(name), version \(version) with installable_condition \(installableCondition)"
                )
                return false
            }
        }
        return true
    }

    /// Returns a boolean to indicate if this machine can use the item under
    /// its deployment, if any. If not, also adds the failure reason to the
    /// rejected_items list.
    func deploymentOK(_ item: PkgInfo) -> Bool {
        let (rejection, reportEntry) = evaluateDeployment(item, machine: machine)
        if let reportEntry {
            let entryKey = "\(item.name ?? "") \(item.version ?? "")"
            DeploymentRecords.shared.addReportEntry(reportEntry, for: entryKey)
        }
        if let rejection {
            rejectedItems.append(rejection)
            return false
        }
        return true
    }

    var version = itemVersion
    var (name, includedVersion) = nameAndVersion(itemName, onlySplitOnHyphens: true)
    if !includedVersion.isEmpty, version.isEmpty {
        version = includedVersion
    }
    if !version.isEmpty {
        version = trimVersionString(version)
    } else {
        version = "latest"
    }
    if skipMinimumOSCheck {
        display.debug1("Looking for detail for: \(name), version \(version), ignoring minimum_os_version...")
    } else {
        display.debug1("Looking for detail for: \(name), version \(version)...")
    }
    // unicode normalize the name
    name = (name as NSString).precomposedStringWithCanonicalMapping

    for catalogName in catalogList {
        if let catalogDB = Catalogs.shared.get(catalogName),
           let itemsMatchingName = catalogDB.named[name]
        {
            var indexList = [Int]()
            if version == "latest" {
                // order all our itemss, highest version first
                var versionList = Array(itemsMatchingName.keys)
                versionList.sort {
                    MunkiVersion($0) > MunkiVersion($1)
                }
                for versionKey in versionList {
                    indexList += itemsMatchingName[versionKey] ?? []
                }
            } else if let indexes = itemsMatchingName[version] {
                indexList = indexes
            }
            if !indexList.isEmpty {
                display.debug1("Considering \(indexList.count) items with name \(name) from catalog \(catalogName)")
            }
            for index in indexList {
                // iterate through list of items with matching name, highest
                // version first, looking for first one that passes all the
                // conditional tests (if any)
                let item = catalogDB.items[index]
                if munkiVersionOK(item),
                   osVersionOK(item),
                   cpuArchOK(item),
                   await installableConditionOK(item),
                   deploymentOK(item)
                {
                    display.debug1("Found \(item.nameOrUnknown), version \(item.versionOrUnknown) in catalog \(catalogName)")
                    return item
                }
            }
        }
    }
    // if we got this far, we didn't find it
    display.debug1("No applicable item found for name '\(name)'")
    for reason in rejectedItems {
        if suppressWarnings {
            display.debug1(reason)
        } else {
            display.warning(reason)
        }
    }
    return nil
}

/// Retrieves the catalogs from the server and populates our Catalogs object.
func getCatalogs(_ catalogList: [String]) {
    for catalogName in catalogList {
        if Catalogs.shared.list().contains(catalogName) {
            continue
        }
        guard let catalogPath = downloadCatalog(catalogName) else {
            display.error("Could not download catalog \(catalogName)")
            continue
        }
        do {
            if let catalogData = try readPlist(fromFile: catalogPath) as? [PlistDict] {
                Catalogs.shared.set(
                    catalogName,
                    to: Report.shared.whileCaching { makeCatalogDB(catalogData) }
                )
            } else {
                throw PlistError.readError(description: "plist is in wrong format")
            }
        } catch {
            display.error("Retrieved catalog is invalid: \(error.localizedDescription)")
        }
    }
}

/// Removes any catalog files that are no longer in use by this client
func cleanUpCatalogs() {
    let catalogsToKeep = Catalogs.shared.list()
    let catalogsDir = managedInstallsDir(subpath: "catalogs")
    cleanUpDir(catalogsDir, keeping: catalogsToKeep)
}
