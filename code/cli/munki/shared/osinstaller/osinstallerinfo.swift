//
//  osinstallerinfo.swift
//  munki
//
//  Created by Greg Neagle on 5/2/25.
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

// functions for retrieving info about osinstallers
// may not call display* functions or munkilog* functions

import Foundation

/// Check to see if path appears to be a macOS Install app
func pathIsInstallMacOSApp(_ path: String) -> Bool {
    let startosinstallPath = (path as NSString).appendingPathComponent(
        "Contents/Resources/startosinstall"
    )
    return FileManager.default.fileExists(atPath: startosinstallPath)
}

/// Returns the path to the first Install macOS.app found the top level of dirpath, or nil
func findInstallMacOSApp(_ dirpath: String) -> String? {
    let filemanager = FileManager.default
    if let filelist = try? filemanager.contentsOfDirectory(atPath: dirpath) {
        for item in filelist {
            let itemPath = (dirpath as NSString).appendingPathComponent(item)
            if pathIsInstallMacOSApp(itemPath) {
                return itemPath
            }
        }
    }
    return nil
}

/// Info parsed out of a macOS installer app
struct MacOSInstallerInfo {
    var version: String
    /// nil if the app doesn't list any
    var supportedDeviceModels: [String]?
}

/// Returns info parsed out of OS Installer app
func getInfoFromInstallMacOSApp(_ appPath: String) throws -> MacOSInstallerInfo {
    let installInfoPlist = (appPath as NSString).appendingPathComponent("Contents/SharedSupport/InstallInfo.plist")
    if pathIsRegularFile(installInfoPlist) {
        if let installInfo = try? readPlist(fromFile: installInfoPlist) as? PlistDict,
           let imageInfo = installInfo["System Image Info"] as? PlistDict,
           let version = imageInfo["version"] as? String
        {
            return MacOSInstallerInfo(version: version)
        }
        throw MunkiError("Could not get info from Contents/SharedSupport/InstallInfo.plist")
    }
    let sharedSupportDmg = (appPath as NSString).appendingPathComponent("Contents/SharedSupport/SharedSupport.dmg")
    if pathIsRegularFile(sharedSupportDmg) {
        guard let mountpoint = try? mountdmg(sharedSupportDmg) else {
            throw MunkiError("Could not mount Contents/SharedSupport/SharedSupport.dmg")
        }
        defer {
            do {
                try unmountdmg(mountpoint)
            } catch {
                printStderr(error.localizedDescription)
            }
        }
        let plistPath = (mountpoint as NSString).appendingPathComponent("com_apple_MobileAsset_MacSoftwareUpdate/com_apple_MobileAsset_MacSoftwareUpdate.xml")
        do {
            if let plist = try readPlist(fromFile: plistPath) as? PlistDict,
               let assets = plist["Assets"] as? [PlistDict],
               let version = assets.first?["OSVersion"] as? String
            {
                let models = assets.flatMap { $0["SupportedDeviceModels"] as? [String] ?? [] }
                return MacOSInstallerInfo(
                    version: version,
                    supportedDeviceModels: models.isEmpty ? nil : models
                )
            }
        } catch {
            throw MunkiError("Could not parse com_apple_MobileAsset_MacSoftwareUpdate.xml")
        }
    }
    throw MunkiError("Could not parse info from \((appPath as NSString).lastPathComponent)")
}

/// Generates an NSPredicate expression to be used as an installable
/// condition limiting the hardware models this item is applicable for
func generateInstallableCondition(_ models: [String]) -> String {
    var predicates = [String]()
    let boardIDs = models.filter { $0.hasPrefix("Mac-") }
    let deviceIDs = models.filter { !$0.hasPrefix("Mac-") }
    if !boardIDs.isEmpty {
        let boardIDList = boardIDs.map { "\"\($0)\"" }.joined(separator: ", ")
        predicates.append("board_id IN {\(boardIDList)}")
    }
    if !deviceIDs.isEmpty {
        let deviceIDList = deviceIDs.map { "\"\($0)\"" }.joined(separator: ", ")
        predicates.append("device_id IN {\(deviceIDList)}")
    }
    return predicates.joined(separator: " OR ")
}

/// Returns additional pkginfo from macOS installer at app_path,
/// describing a stage_os_installer item
func makeStageOSInstallerPkgInfo(_ appPath: String) throws -> PkgInfo {
    // calculate the size of the installer app
    let appSize = getSizeOfDirectory(appPath) / 1024 // this value is kbytes
    let appName = (appPath as NSString).lastPathComponent
    let appInfo = try getInfoFromInstallMacOSApp(appPath)
    let version = appInfo.version

    let displayNameStaged = (appName as NSString).deletingPathExtension
    let macOSName = displayNameStaged.replacingOccurrences(of: "Install ", with: "")
    let displayName = "\(macOSName) Installer"
    let munkiItemName = displayNameStaged.replacingOccurrences(of: " ", with: "_")
    let description = "Downloads \(macOSName) installer"
    let descriptionStaged = "Installs \(macOSName), version \(version)"

    var installedSize = Int(35.5 * 1024 * 1024)
    let minimumMunkiVersion = "6.0.0"
    let minimumOSVersion = "10.9"
    if version.hasPrefix("11.") {
        // https://support.apple.com/en-us/HT211238
        // use initial values
    } else if version.hasPrefix("12.") {
        // https://support.apple.com/en-us/HT212551
        installedSize = Int(26 * 1024 * 1024)
    } else {
        // no published guidance from Apple, just use same as Monterey
        installedSize = Int(26 * 1024 * 1024)
    }

    var pkginfo: PkgInfo = [
        "description": description,
        "description_staged": descriptionStaged,
        "display_name": displayName,
        "display_name_staged": displayNameStaged,
        "installed_size": appSize,
        "installed_size_staged": installedSize,
        "installer_type": "stage_os_installer",
        "minimum_munki_version": minimumMunkiVersion,
        "minimum_os_version": minimumOSVersion,
        "name": munkiItemName,
        "uninstallable": true,
        "version": version,
    ]

    if let models = appInfo.supportedDeviceModels {
        pkginfo["installable_condition_disabled"] = generateInstallableCondition(models)
    }

    return pkginfo
}

/// Returns the path to the StagedOSInstaller.plist (which may or may not actually exist)
func stagedOSInstallerInfoPath() -> String {
    return managedInstallsDir(subpath: "StagedOSInstaller.plist")
}

/// The contents of StagedOSInstaller.plist, for managedsoftwareupdate and Managed Software
/// Center: a macOS installer that is ready to open
struct StagedOSInstaller: PlistRecord {
    var plist: PlistDict

    init(_ plist: PlistDict) {
        self.plist = plist
    }

    /// Describes the installer that an item stages. nil if the item doesn't say where it goes.
    init?(item: some PlistRecord) {
        guard let path = getOSInstallerPath(item) else {
            return nil
        }
        self.init([
            "osinstaller_path": path,
            "name": item.string("name") ?? "",
            "display_name": item.string("display_name_staged") ?? item.string("display_name") ?? item.string("name") ?? "",
            "description": item.string("description_staged") ?? item.string("description") ?? "",
            "installed_size": item.int("installed_size_staged") ?? item.int("installed_size") ?? item.int("installer_item_size") ?? 0,
            "installed": false,
            "version_to_install": item.string("version_to_install") ?? item.string("version") ?? "UNKNOWN",
            "developer": item.string("developer") ?? "Apple",
        ])
        // optional keys to copy if they exist
        for key in ["category", "icon_name", "localized_strings"] {
            plist[key] = item[key]
        }
    }

    /// The path of the installer app. nil if it is empty, too
    var path: String? { nonEmptyString("osinstaller_path") }
    var name: String? { string("name") }
    /// The display name, or the name if there's none
    var visibleName: String { nonEmptyString("display_name") ?? nonEmptyString("name") ?? "" }
    var versionToInstall: String? { string("version_to_install") }
}

/// Returns the expected path to the locally staged macOS installer
func getOSInstallerPath(_ item: some PlistRecord) -> String? {
    guard let itemsToCopy: [ItemToCopy] = item.records("items_to_copy"),
          let copiedItem = itemsToCopy.first
    else {
        return nil
    }
    let destinationItem = copiedItem.destinationItem ?? ""
    guard let destinationPath = copiedItem.destinationPath, !destinationPath.isEmpty else {
        // destinationItem better contain a full path to the destination
        return destinationItem
    }
    // destinationPath should path to the directory the item should be copied to
    let copiedName = destinationItem.isEmpty ? copiedItem.sourceItem ?? "" : destinationItem
    return (destinationPath as NSString).appendingPathComponent(pathBaseName(copiedName))
}
