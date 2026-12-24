//
//  pkginfolib.swift
//  functions used by makepkginfo to create pkginfo files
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

// This implementation drops support for:
//   - pkginfo creation for configuration profiles
//   - pkginfo creation for Apple Update Metadata
//   - special handling of Adobe installers

import Foundation

/// Helps us record  information about the environment in which the pkginfo was
/// created so we have a bit of an audit trail. Returns a dictionary.
func pkginfoMetadata() -> PlistDict {
    var metadata = PlistDict()
    metadata["created_by"] = NSUserName()
    metadata["creation_date"] = Date()
    metadata["munki_version"] = getVersion()
    metadata["os_version"] = getOSVersion(onlyMajorMinor: false)
    return metadata
}

/// Gets package metadata for the package at pkgpath.
/// Returns pkginfo
func createPkgInfoFromPkg(_ pkgpath: String,
                          options: PkginfoOptions) throws -> PlistDict
{
    var info = PlistDict()

    if hasValidPackageExt(pkgpath) {
        info = try getPackageMetaData(pkgpath)
        if options.pkg.installerChoices {
            if let installerChoices = getChoiceChangesXML(pkgpath) {
                info["installer_choices_xml"] = installerChoices
            }
        }
        if !pathIsDirectory(pkgpath) {
            // generate and add installer_item_size
            if let attributes = try? FileManager.default.attributesOfItem(atPath: pkgpath) {
                let filesize = (attributes as NSDictionary).fileSize()
                info["installer_item_size"] = Int(filesize / 1024)
            }
            info["installer_item_hash"] = sha256hash(file: pkgpath)
        }
    }
    return info
}

/// Attempt to read a file with the same name as the input string and return its text,
/// otherwise return the input string
func readFileOrString(_ fileNameOrString: String) throws -> String {
    let expandedPath = (fileNameOrString as NSString).expandingTildeInPath
    if !pathExists(expandedPath) {
        return fileNameOrString
    }
    return try fileContents(fileNameOrString)
}

/// If path appears to be inside the repo's pkgs directory, return a path relative to the pkgs dir
/// Otherwise, return the basename
func repoPkgPath(_ path: String) -> String {
    let absPath = getAbsolutePath(path)
    if let repourl = adminPref("repo_url") as? String,
       let url = URL(string: repourl),
       url.scheme == "file"
    {
        let repoPkgsPath = (url.path as NSString).appendingPathComponent("pkgs")
        if absPath.hasPrefix(repoPkgsPath) {
            // return portion of absPath after /pkgs/
            let pkgsPath = absPath.components(separatedBy: "/").drop(while: { $0 != "pkgs" })
            return pkgsPath.dropFirst().joined(separator: "/")
        }
    }
    return (path as NSString).lastPathComponent
}

/// return contents of file at path, expanding tilde as needed
func fileContents(_ path: String) throws -> String {
    let expandedPath = (path as NSString).expandingTildeInPath
    do {
        return try String(contentsOfFile: expandedPath, encoding: .utf8)
    } catch {
        throw MunkiError("Failed to read file \(expandedPath): \(error)")
    }
}

/// Return a pkginfo dictionary for installeritem
func makepkginfo(_ filepath: String?,
                 options: PkginfoOptions) throws -> PlistDict
{
    var pkginfo = PlistDict()
    let hasInstallerItem = !(filepath ?? "").isEmpty
    if let filepath, hasInstallerItem {
        pkginfo = try createPkgInfoFromInstallerItem(filepath, options: options)
        if let uninstalleritem = options.pkg.uninstalleritem {
            try addUninstallerItem(uninstalleritem, to: &pkginfo)
        }
        addDefaultUninstallMethod(to: &pkginfo)
    } else if options.type.nopkg {
        pkginfo["installer_type"] = "nopkg"
    }

    try addDescriptiveKeys(to: &pkginfo, options: options)
    addInstalls(to: &pkginfo, options: options.installs)
    try addScripts(to: &pkginfo, options: options.script)

    // more options and pkginfo bits
    if hasInstallerItem || options.type.nopkg {
        pkginfo["_metadata"] = pkginfoMetadata()
        pkginfo["autoremove"] = options.other.autoremove
        if pkginfo["catalogs"] == nil {
            pkginfo["catalogs"] = ["testing"]
        }
    }
    try addInstallConditions(to: &pkginfo, options: options)
    addRelationships(to: &pkginfo, options: options)
    if let notes = options.other.notes {
        pkginfo["notes"] = try readFileOrString(notes)
    }
    return pkginfo
}

/// Creates pkginfo for a disk image or package
private func createPkgInfoFromInstallerItem(_ filepath: String,
                                            options: PkginfoOptions) throws -> PlistDict
{
    var installeritem = filepath
    if !FileManager.default.fileExists(atPath: installeritem) {
        throw MunkiError("File \(installeritem) does not exist")
    }

    // is this the mountpoint for a mounted disk image?
    if pathIsVolumeMountPoint(installeritem),
       let dmgPath = diskImageForMountPoint(installeritem)
    {
        // use the disk image instead of the original item
        installeritem = dmgPath
    }

    var pkginfo: PlistDict
    if hasValidDiskImageExt(installeritem) {
        pkginfo = try createPkgInfoFromDmg(installeritem, options: options)
        if pkginfo.isEmpty {
            throw MunkiError("Could not find a supported installer item in \(installeritem)")
        }
        if dmgIsWritable(installeritem), options.hidden.printWarnings {
            printStderr("WARNING: \(installeritem) is a writable disk image. Checksum verification is not supported.")
            pkginfo["installer_item_hash"] = "N/A"
        }
    } else if hasValidPackageExt(installeritem) {
        if let installerTypeRequested = options.type.installerType, options.hidden.printWarnings {
            printStderr("WARNING: installer_type requested is \(installerTypeRequested.rawValue). Provided installer item appears to be an Apple pkg.")
        }
        pkginfo = try createPkgInfoFromPkg(installeritem, options: options)
        if pkginfo.isEmpty {
            throw MunkiError("\(installeritem) doesn't appear to be a valid installer item.")
        }
        if pathIsDirectory(installeritem), options.hidden.printWarnings {
            printStderr("WARNING: \(installeritem) is a bundle-style package!\nTo use it with Munki, you should encapsulate it in a disk image.")
        }
    } else {
        throw MunkiError("\(installeritem) is not a supported installer item!")
    }
    pkginfo["installer_item_location"] = repoPkgPath(installeritem)
    return pkginfo
}

private func addUninstallerItem(_ uninstalleritem: String, to pkginfo: inout PlistDict) throws {
    pkginfo["uninstallable"] = true
    pkginfo["uninstall_method"] = "uninstall_package"
    let minMunkiVers = pkginfo["minimum_munki_version"] as? String ?? "0"
    if MunkiVersion(minMunkiVers) > MunkiVersion("6.2") {
        pkginfo["minimum_munki_version"] = "6.2"
    }
    if !FileManager.default.fileExists(atPath: uninstalleritem) {
        throw MunkiError("No uninstaller item at \(uninstalleritem)")
    }
    pkginfo["uninstaller_item_location"] = repoPkgPath(uninstalleritem)
    pkginfo["uninstaller_item_hash"] = sha256hash(file: uninstalleritem)
    if let attributes = try? FileManager.default.attributesOfItem(atPath: uninstalleritem) {
        let filesize = (attributes as NSDictionary).fileSize()
        pkginfo["uninstaller_item_size"] = Int(filesize / 1024)
    }
}

/// If there's no uninstall method yet, and we have receipts,
/// assume we can uninstall using them
private func addDefaultUninstallMethod(to pkginfo: inout PlistDict) {
    if pkginfo["uninstall_method"] == nil,
       let receipts = pkginfo["receipts"] as? [PlistDict],
       !receipts.isEmpty
    {
        pkginfo["uninstallable"] = true
        pkginfo["uninstall_method"] = "removepackages"
    }
}

extension PlistDict {
    /// Sets the value for a key, unless the new value is nil
    fileprivate mutating func set(_ key: String, _ value: Any?) {
        if let value {
            self[key] = value
        }
    }
}

/// Adds the keys that say what the item is and which catalogs it's in
private func addDescriptiveKeys(to pkginfo: inout PlistDict, options: PkginfoOptions) throws {
    if !options.other.catalog.isEmpty {
        pkginfo["catalogs"] = options.other.catalog
    }
    if let description = options.override.description {
        pkginfo["description"] = try readFileOrString(description)
    }
    pkginfo.set("display_name", options.override.displayname)
    pkginfo.set("name", options.override.name)
    pkginfo.set("version", options.override.pkgvers)
    pkginfo.set("category", options.other.category)
    pkginfo.set("developer", options.other.developer)
    pkginfo.set("icon_name", options.other.iconName)
}

/// Adds an installs array for the files the admin specified, and works out a minimum OS
/// version from any applications in the installs array
private func addInstalls(to pkginfo: inout PlistDict, options: GeneratingInstallsOptions) {
    var installs = [PlistDict]()
    for var file in options.file {
        if file != "/", file.hasSuffix("/") {
            file.removeLast()
        }
        if FileManager.default.fileExists(atPath: file) {
            installs.append(createInstallsItem(file))
        } else {
            printStderr("Item \(file) doesn't exist. Skipping.")
        }
    }
    if !installs.isEmpty {
        pkginfo["installs"] = installs
    }
    pkginfo.set("minimum_os_version", getMinimumOSVersionFromInstallsApps(pkginfo))
}

private func addScripts(to pkginfo: inout PlistDict, options: ScriptOptions) throws {
    // TODO: verify scripts start with a shebang line?
    for (key, path) in [
        ("installcheck_script", options.installcheckScript),
        ("uninstallcheck_script", options.uninstallcheckScript),
        ("postinstall_script", options.postinstallScript),
        ("preinstall_script", options.preinstallScript),
        ("postuninstall_script", options.postuninstallScript),
        ("preuninstall_script", options.preuninstallScript),
        ("uninstall_script", options.uninstallScript),
        ("version_script", options.versionScript),
    ] {
        if let path {
            pkginfo[key] = try fileContents(path)
        }
    }
    if options.uninstallScript != nil {
        pkginfo["uninstall_method"] = "uninstall_script"
        pkginfo["uninstallable"] = true
    }
}

/// Adds the keys that say which machines can install the item, and when and how
private func addInstallConditions(to pkginfo: inout PlistDict, options: PkginfoOptions) throws {
    pkginfo.set("minimum_munki_version", options.other.minimumMunkiVersion)
    if options.other.onDemand {
        pkginfo["OnDemand"] = true
    }
    if options.force.unattendedInstall {
        pkginfo["unattended_install"] = true
    }
    if options.force.unattendedUninstall {
        pkginfo["unattended_uninstall"] = true
    }
    pkginfo.set("minimum_os_version", options.other.minimumOSVersion)
    pkginfo.set("maximum_os_version", options.other.maximumOSVersion)
    if !options.other.supportedArchitectures.isEmpty {
        pkginfo["supported_architectures"] = options.other.supportedArchitectures.map(\.rawValue)
    }
    if let forceInstallAfterDate = options.force.forceInstallAfterDate {
        pkginfo.set("force_install_after_date", ISO8601DateFormatter().date(from: forceInstallAfterDate))
    }
    try pkginfo.set("deployment", options.deployment.pkginfoValue())
    pkginfo.set("RestartAction", options.override.restartAction?.rawValue)
    pkginfo.set("RestartActionForUninstall", options.override.restartActionForUninstall?.rawValue)
    pkginfo.set("download_on_low_data", options.other.downloadOnLowData?.rawValue)
}

/// Adds the keys about other items and applications, and how to install and uninstall
private func addRelationships(to pkginfo: inout PlistDict, options: PkginfoOptions) {
    if !options.other.updateFor.isEmpty {
        pkginfo["update_for"] = options.other.updateFor
    }
    if !options.other.requires.isEmpty {
        pkginfo["requires"] = options.other.requires
    }
    if !options.other.blockingApplication.isEmpty {
        pkginfo["blocking_applications"] = options.other.blockingApplication
    }
    if let uninstallMethod = options.override.uninstallMethod {
        pkginfo["uninstall_method"] = uninstallMethod
        pkginfo["uninstallable"] = true
    }
    if !options.pkg.installerEnvironment.isEmpty {
        pkginfo["installer_environment"] = options.pkg.installerEnvironmentDict
    }
}

/// prints a warning to stdout if the pkginfo lack info needed to determine if an item is installed
func warnIfNoValidInstallsCriteria(_ pkginfo: PlistDict) {
    if pkginfo["OnDemand"] as? Bool == true ||
        !(pkginfo["installcheck_script"] as? String ?? "").isEmpty ||
        !(pkginfo["version_script"] as? String ?? "").isEmpty ||
        !(pkginfo["installs"] as? [PlistDict] ?? []).isEmpty ||
        !(pkginfo["receipts"] as? [PlistDict] ?? []).isEmpty
    {
        return
    }
    let name = pkginfo["name"] as? String ?? "UNKNOWN"
    printStderr(
        """

        WARNING: pkginfo for \(name) contains no installation check info!
            No useful receipts were detected, and no 'installs' items were provided.
            If you do not add an 'installs' item, a version_script, or an installcheck_script,
            Munki will have no way to determine the item's installation state.
            This can result in repeated installation attempts or failure to
            attempt installation at all.

        """
    )
}
