//
//  iconimport.swift
//  munki
//
//  Created by Greg Neagle on 7/10/24.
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

/// Return repo identifier for icon
func getIconIdentifier(_ pkginfo: PlistDict) -> String {
    let itemName = pkginfo.getString(for: "name")
    var iconName = pkginfo.getString(for: "icon_name", fallback: itemName)
    if (iconName as NSString).pathExtension.isEmpty {
        iconName += ".png"
    }
    return ("icons" as NSString).appendingPathComponent(iconName)
}

/// Returns true if there is an icon for this item in the repo
func iconIsInRepo(_ repo: Repo, pkginfo: PlistDict) async -> Bool {
    let iconIdentifier = getIconIdentifier(pkginfo)
    do {
        let iconList = try await listItemsOfKind(repo, "icons")
        return iconList.contains(iconIdentifier)
    } catch let error as MunkiError {
        printStderr("Unable to get list of icons: \(error.description)")
        return false
    } catch {
        printStderr("Unable to get list of icons: \(error)")
        return false
    }
}

/// Convert icon file to png and save to repo icon path.
/// Returns resource path to icon in repo
func convertAndInstallIcon(_ repo: Repo, name: String, iconPath: String) async throws -> String {
    guard let tmpDir = TempDir.shared.makeTempDir() else {
        throw MunkiError("Could not create a temp directory")
    }
    defer {
        try? FileManager.default.removeItem(atPath: tmpDir)
    }
    let pngName = "\(name).png"
    let iconIdentifier = "icons/" + pngName
    let localPNGpath = (tmpDir as NSString).appendingPathComponent(pngName)
    if convertIconToPNG(iconPath: iconPath, destinationPath: localPNGpath) {
        do {
            try await repo.put(iconIdentifier, fromFile: localPNGpath)
            return iconIdentifier
        } catch let error as MunkiError {
            throw MunkiError("Could not create icon \(pngName) in repo: \(error.description)")
        } catch {
            throw MunkiError("Could not create icon \(pngName) in repo: \(error)")
        }
    }
    throw MunkiError("Could not create icon \(pngName) in repo: failed to convert icon to png")
}

/// Generates a product icon from a startosinstall item
/// and uploads to the repo. Returns repo identifier for icon
func generatePNGFromStartOSInstallItem(_ repo: Repo, installerDMG: String, itemname: String) async throws -> String {
    do {
        let mountpoint = try mountdmg(installerDMG)
        defer {
            do {
                try unmountdmg(mountpoint)
            } catch {
                printStderr(error.localizedDescription)
            }
        }
        if let appPath = findInstallMacOSApp(mountpoint),
           let iconPath = findIconForApp(appPath)
        {
            return try await convertAndInstallIcon(
                repo, name: itemname, iconPath: iconPath
            )
        }
        throw MunkiError("Unexpected error generating PNG from installer dmg")
    } catch let error as MunkiError {
        throw MunkiError("Could not mount installer dmg: \(error.description)")
    } catch {
        throw MunkiError("Unexpected error generating PNG from app on disk image: \(error)")
    }
}

/// Generates a product icon from a copy_from_dmg item
/// and uploads to the repo. Returns repo path to icon
func generatePNGFromDMGitem(_ repo: Repo, dmgPath: String, pkginfo: PlistDict) async throws -> String {
    guard let itemname = pkginfo["name"] as? String else {
        throw MunkiError("pkginfo is missing 'name'")
    }
    do {
        let mountpoint = try mountdmg(dmgPath)
        defer {
            do {
                try unmountdmg(mountpoint)
            } catch {
                printStderr(error.localizedDescription)
            }
        }
        if let itemsToCopy = pkginfo["items_to_copy"] as? [PlistDict] {
            for copyItem in itemsToCopy {
                guard let sourceItem = copyItem["source_item"] as? String else { continue }
                let sourcePath = (mountpoint as NSString).appendingPathComponent(sourceItem)
                if sourceItem.hasSuffix(".app") {
                    // direct app — use it
                    if let iconPath = findIconForApp(sourcePath) {
                        return try await convertAndInstallIcon(repo, name: itemname, iconPath: iconPath)
                    }
                } else if pathIsDirectory(sourcePath), !isApplication(sourcePath) {
                    // folder containing apps — use icon from first app found
                    let apps = applicationsInDirectory(sourcePath)
                    for appName in apps {
                        let appPath = (sourcePath as NSString).appendingPathComponent(appName)
                        if let iconPath = findIconForApp(appPath) {
                            return try await convertAndInstallIcon(repo, name: itemname, iconPath: iconPath)
                        }
                    }
                }
            }
        }
        // it's not an error if nothing we copy is an app
        return ""
    } catch let error as MunkiError {
        throw MunkiError("Could not mount installer dmg: \(error.description)")
    } catch {
        throw MunkiError("Unexpected error generating PNG from app on disk image: \(error)")
    }
}

/// Generates a product icon (or candidate icons) from an installer pkg
/// and uploads to the repo. Returns repo path(s) to icon(s)
/// itemPath can be a path to a disk image or to a package
func generatePNGsFromPkg(_ repo: Repo, itemPath: String, pkginfo: PlistDict, importMultiple: Bool = true) async throws -> [String] {
    guard let itemname = pkginfo["name"] as? String else {
        // this should essentially never happen
        throw MunkiError("Pkginfo is missing 'name': \(pkginfo)")
    }
    var iconPaths = [String]()
    var importedPaths = [String]()
    var pkgPath = ""
    var mountpoint = ""
    defer {
        if !mountpoint.isEmpty {
            do {
                try unmountdmg(mountpoint)
            } catch {
                printStderr(error.localizedDescription)
            }
        }
    }
    if hasValidDiskImageExt(itemPath) {
        let dmgPath = itemPath
        mountpoint = try mountdmg(dmgPath)
        if let pkginfoPkgPath = pkginfo["package_path"] as? String {
            pkgPath = (mountpoint as NSString).appendingPathComponent(pkginfoPkgPath)
        } else {
            // look for first package at root of mounted disk image
            let filelist = try FileManager.default.contentsOfDirectory(atPath: mountpoint)
            for item in filelist {
                if hasValidPackageExt(item) {
                    pkgPath = (mountpoint as NSString).appendingPathComponent(item)
                    break
                }
            }
        }
    } else if hasValidPackageExt(itemPath) {
        pkgPath = itemPath
    }
    if !pkgPath.isEmpty {
        if pathIsDirectory(pkgPath) {
            iconPaths = extractAppIconsFromBundlePkg(pkgPath)
        } else {
            iconPaths = extractAppIconsFromFlatPkg(pkgPath)
        }
    }
    if iconPaths.count == 1 {
        let importedPath = try await convertAndInstallIcon(
            repo, name: itemname, iconPath: iconPaths[0]
        )
        if !importedPath.isEmpty {
            importedPaths = [importedPath]
        }
    } else if iconPaths.count > 1, importMultiple {
        var index = 0
        for icon in iconPaths {
            index += 1
            let iconname = itemname + "_\(index)"
            let importedPath = try await convertAndInstallIcon(
                repo, name: iconname, iconPath: icon
            )
            if !importedPath.isEmpty {
                importedPaths.append(importedPath)
            }
        }
    }
    return importedPaths
}

/// Saves a product icon to the repo. Returns repo path.
func copyIconToRepo(_ repo: Repo, iconPath: String) async throws -> String {
    let destPath = "icons"
    let iconName = (iconPath as NSString).lastPathComponent
    let repoIdentifier = (destPath as NSString).appendingPathComponent(iconName)
    do {
        let iconList = try await listItemsOfKind(repo, "icon")
        if iconList.contains(repoIdentifier) {
            // need to first remove existing icon
            do {
                try await repo.delete(repoIdentifier)
            } catch let error as MunkiError {
                throw MunkiError("Could not delete existing icon in repo: \(error.description)")
            } catch {
                throw MunkiError("Could not delete existing icon in repo: \(error)")
            }
        }
    } catch let error as MunkiError {
        throw MunkiError("Could not get list of icons on repo: \(error.description)")
    } catch {
        throw MunkiError("Could not get list of icons on repo: \(error)")
    }
    print("Copying \(iconName) to \(repoIdentifier)...")
    do {
        try await repo.put(repoIdentifier, fromFile: iconPath)
        return repoIdentifier
    } catch let error as MunkiError {
        throw MunkiError("Could not copy icon to repo: \(error.description)")
    } catch {
        throw MunkiError("Could not copy icon to repo: \(error)")
    }
}

/// Extracts an icon (or icons) from an installer item, converts to png, and
/// copies to repo. Returns repo path to imported icon(s)
func extractAndCopyIcon(_ repo: Repo, installerItem: String, pkginfo: PlistDict, importMultiple: Bool = true) async throws -> [String] {
    let installerType = pkginfo["installer_type"] as? String ?? ""
    switch installerType {
    case "copy_from_dmg", "stage_os_installer":
        let importedPath = try await generatePNGFromDMGitem(repo, dmgPath: installerItem, pkginfo: pkginfo)
        if !importedPath.isEmpty {
            return [importedPath]
        }
    case "startosinstall":
        let itemname = pkginfo["name"] as? String ?? "UNKNOWN"
        let importedPath = try await generatePNGFromStartOSInstallItem(repo, installerDMG: installerItem, itemname: itemname)
        if !importedPath.isEmpty {
            return [importedPath]
        }
    case "":
        return try await generatePNGsFromPkg(repo, itemPath: installerItem, pkginfo: pkginfo, importMultiple: importMultiple)
    default:
        throw MunkiError("Can't generate icons for installer_type \(installerType)")
    }
    return [String]()
}
