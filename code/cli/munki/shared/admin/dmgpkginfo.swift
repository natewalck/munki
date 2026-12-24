//
//  dmgpkginfo.swift
//  munki
//
//  Created by Greg Neagle on 7/2/24.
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

/// Returns names of applications found directly inside a directory
func applicationsInDirectory(_ dirpath: String) -> [String] {
    guard let contents = try? FileManager.default.contentsOfDirectory(atPath: dirpath) else {
        return []
    }
    return contents.filter {
        isApplication((dirpath as NSString).appendingPathComponent($0))
    }.sorted()
}

/// Looks for a non-application folder at the root of mountpoint that contains at least one app.
/// Returns the folder name and the sorted list of app names inside it, or nil if not found.
func findFolderWithApps(at mountpoint: String) -> (folderName: String, appNames: [String])? {
    guard let filelist = try? FileManager.default.contentsOfDirectory(atPath: mountpoint) else {
        return nil
    }
    for item in filelist.sorted() {
        let itempath = (mountpoint as NSString).appendingPathComponent(item)
        guard pathIsDirectory(itempath), !isApplication(itempath) else { continue }
        let apps = applicationsInDirectory(itempath)
        if !apps.isEmpty {
            return (item, apps)
        }
    }
    return nil
}

/// Builds an item for a pkginfo "items_to_copy" array
private func createItemToCopy(_ sourceItem: String, options: DragNDropOptions) -> PlistDict {
    var item: PlistDict = [
        "source_item": sourceItem,
        "destination_path": options.destinationpath ?? "/Applications",
    ]
    item["destination_item"] = options.destitemname
    item["user"] = options.user
    item["group"] = options.group
    item["mode"] = options.mode
    return item
}

/// Builds pkginfo for a drag-n-drop folder containing one or more applications.
/// The folder is copied to destinationpath (default /Applications) and each app
/// inside it becomes an entry in the installs array.
func createPkgInfoForFolderWithApps(
    _ mountpoint: String,
    folderName: String,
    appNames: [String],
    options: PkginfoOptions
) -> PlistDict {
    let destinationpath = options.dmg.destinationpath ?? "/Applications"
    let destFolderName = options.dmg.destitemname ?? folderName
    let folderInstallPath = (destinationpath as NSString).appendingPathComponent(destFolderName)
    let folderpath = (mountpoint as NSString).appendingPathComponent(folderName)

    var installsItems = [PlistDict]()
    for appName in appNames {
        let apppath = (folderpath as NSString).appendingPathComponent(appName)
        var installsItem = createInstallsItem(apppath)
        if installsItem.isEmpty {
            continue
        }
        installsItem["path"] = (folderInstallPath as NSString).appendingPathComponent(appName)
        installsItems.append(installsItem)
    }
    guard !installsItems.isEmpty else { return [:] }

    let versions = installsItems.map { MunkiVersion(installsItemVersion($0)) }
    let minimumOSVersions = installsItems.compactMap { $0["minosversion"] as? String }.map { MunkiVersion($0) }

    var info = PlistDict()
    info["name"] = (destFolderName as NSString).deletingPathExtension
    info["version"] = highest(versions, atLeast: MunkiVersion("0.0.0.0.0")).value
    if let first = minimumOSVersions.first {
        info["minimum_os_version"] = highest(minimumOSVersions, atLeast: first).value
    }
    info["installs"] = installsItems
    info["installer_type"] = "copy_from_dmg"
    info["items_to_copy"] = [createItemToCopy(folderName, options: options.dmg)]
    info["uninstallable"] = true
    info["uninstall_method"] = "remove_copied_items"
    return info
}

/// Returns the highest version. If several are equal, such as "1.0" and "1.0.0",
/// returns the first of them.
private func highest(_ versions: [MunkiVersion], atLeast minimum: MunkiVersion) -> MunkiVersion {
    return versions.reduce(minimum) { $1 > $0 ? $1 : $0 }
}

/// Returns the version that Munki will compare for an item in an "installs" array
private func installsItemVersion(_ installsItem: PlistDict) -> String {
    let comparisonKey = installsItem["version_comparison_key"] as? String ?? "CFBundleShortVersionString"
    return installsItem[comparisonKey] as? String ?? "0.0.0.0.0"
}

/// Returns the first application found at the root of a mounted disk image
private func findApplication(at mountpoint: String) -> String? {
    let filelist = try? FileManager.default.contentsOfDirectory(atPath: mountpoint)
    return filelist?.first {
        isApplication((mountpoint as NSString).appendingPathComponent($0))
    }
}

/// Processes a drag-n-drop dmg to build pkginfo
func createPkgInfoForDragNDrop(_ mountpoint: String, options: PkginfoOptions) throws -> PlistDict {
    // if no item was specified, look for an application at root of mounted dmg
    guard let dragNDropItem = options.dmg.item ?? findApplication(at: mountpoint) else {
        // No app found at root; check for a folder containing apps
        // (e.g. folder named "Nuke 17.0v2/" with several .app bundles)
        if let (folderName, appNames) = findFolderWithApps(at: mountpoint) {
            return createPkgInfoForFolderWithApps(
                mountpoint, folderName: folderName, appNames: appNames, options: options
            )
        }
        throw MunkiError("No application found on disk image.")
    }
    guard !dragNDropItem.isEmpty else {
        throw MunkiError("No application found on disk image.")
    }

    // remove mountpoint sequence to make relative path
    let mountpointPattern = mountpoint.hasSuffix("/") ? mountpoint : mountpoint + "/"
    var relativeItem = dragNDropItem
    if relativeItem.hasPrefix(mountpointPattern) {
        relativeItem = String(relativeItem.dropFirst(mountpointPattern.count))
    }

    // If --item pointed at a folder (not an app), treat it as a folder-with-apps
    let relativeItemPath = (mountpoint as NSString).appendingPathComponent(relativeItem)
    if pathIsDirectory(relativeItemPath), !isApplication(relativeItemPath) {
        let appNames = applicationsInDirectory(relativeItemPath)
        if !appNames.isEmpty {
            return createPkgInfoForFolderWithApps(
                mountpoint, folderName: relativeItem, appNames: appNames, options: options
            )
        }
    }

    // continue as copy_from_dmg item
    let itempath = (mountpoint as NSString).appendingPathComponent(dragNDropItem)
    var installsitem = createInstallsItem(itempath)
    if installsitem.isEmpty {
        return [:]
    }
    let destItemFilename = ((options.dmg.destitemname ?? relativeItem) as NSString).lastPathComponent
    installsitem["path"] = ((options.dmg.destinationpath ?? "/Applications") as NSString)
        .appendingPathComponent(destItemFilename)

    var info = PlistDict()
    info["name"] = installsitem["CFBundleName"] as? String ?? (relativeItem as NSString).deletingPathExtension
    info["version"] = installsItemVersion(installsitem)
    info["minimum_os_version"] = installsitem["minosversion"] as? String
    info["installs"] = [installsitem]
    info["installer_type"] = "copy_from_dmg"
    info["items_to_copy"] = [createItemToCopy(relativeItem, options: options.dmg)]
    info["uninstallable"] = true
    info["uninstall_method"] = "remove_copied_items"

    // Should we add extra info for a stage_os_installer item?
    if pathIsInstallMacOSApp(itempath),
       options.type.installerType == nil || options.type.installerType == .stage_os_installer
    {
        let additionalInfo = try makeStageOSInstallerPkgInfo(itempath)
        // merge the additionalPkgInfo, giving it priority
        info.merge(additionalInfo) { _, second in second }
    }
    return info
}

/// Mounts a disk image if it"s not already mounted
/// Builds pkginfo for the first installer item found at the root level,
/// or a specific one if specified by options.pkgname or options.item
/// Unmounts the disk image if it wasn't already mounted
func createPkgInfoFromDmg(_ dmgpath: String,
                          options: PkginfoOptions) throws -> PlistDict
{
    var info = PlistDict()
    let wasAlreadyMounted = diskImageIsMounted(dmgpath)
    var mountpoint = ""
    do {
        mountpoint = try mountdmg(dmgpath, useExistingMounts: true)
    } catch let error as MunkiError {
        throw MunkiError("Could not mount \(dmgpath): \(error.description)")
    }
    guard !mountpoint.isEmpty else {
        throw MunkiError("No mountpoint for \(dmgpath)")
    }
    if let pkgname = options.pkg.pkgname {
        // a package was specified
        let pkgpath = (mountpoint as NSString).appendingPathComponent(pkgname)
        info = try createPkgInfoFromPkg(pkgpath, options: options)
        info["package_path"] = pkgname
    } else if options.dmg.item == nil {
        // look for first package at the root of the mounted dmg
        if let filelist = try? FileManager.default.contentsOfDirectory(atPath: mountpoint) {
            for item in filelist {
                if hasValidPackageExt(item) {
                    let pkgpath = (mountpoint as NSString).appendingPathComponent(item)
                    info = try createPkgInfoFromPkg(pkgpath, options: options)
                    break
                }
            }
        }
    }
    if info.isEmpty {
        // maybe this is a drag-n-drop disk image
        if let dragNDropInfo = try? createPkgInfoForDragNDrop(
            mountpoint, options: options
        ) {
            info = dragNDropInfo
        }
    }
    if !info.isEmpty {
        // generate and add installer_item_size
        if let attributes = try? FileManager.default.attributesOfItem(atPath: dmgpath) {
            let filesize = (attributes as NSDictionary).fileSize()
            info["installer_item_size"] = Int(filesize / 1024)
        }
        info["installer_item_hash"] = sha256hash(file: dmgpath)
    }
    // eject the dmg
    if !wasAlreadyMounted {
        do {
            try unmountdmg(mountpoint)
        } catch {
            printStderr(error.localizedDescription)
        }
    }
    return info
}
