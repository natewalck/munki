//
//  installsitems.swift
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

/// Creates an item for a pkginfo "installs" array
/// Determines if the item is an application, bundle, Info.plist, or a file or
/// directory and gets additional metadata for later comparison.
func createInstallsItem(_ itempath: String) -> PlistDict {
    var info = PlistDict()
    if let plist = getBundleInfo(itempath) {
        if isApplication(itempath) {
            info["type"] = "application"
        } else {
            info["type"] = "bundle"
        }
        for key in ["CFBundleName", "CFBundleIdentifier",
                    "CFBundleShortVersionString", "CFBundleVersion"]
        {
            if let value = plist[key] as? String {
                info[key] = value
            }
        }
        if let minOSVers = plist["LSMinimumSystemVersion"] as? String {
            info["minosversion"] = minOSVers
        } else if let minOSVersByArch = plist["LSMinimumSystemVersionByArchitecture"] as? [String: String] {
            // get the highest/latest of all the minimum os versions
            let minOSVersions = minOSVersByArch.values
            let versions = minOSVersions.map { MunkiVersion($0) }
            if let maxVersion = versions.max() {
                info["minosversion"] = maxVersion.value
            }
        } else if let minSysVers = plist["SystemVersionCheck:MinimumSystemVersion"] as? String {
            info["minosversion"] = minSysVers
        }
    } else if let plist = try? readPlist(fromFile: itempath) as? PlistDict {
        // we must be a plist
        info["type"] = "plist"
        for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
            if let value = plist[key] as? String {
                info[key] = value
            }
        }
    }
    // help the admin by switching to CFBundleVersion if CFBundleShortVersionString
    // value seems invalid
    if let shortVersionString = info["CFBundleShortVersionString"] as? String {
        let shortVersionStringFirst = String(shortVersionString.first ?? "X")
        if !"0123456789".contains(shortVersionStringFirst) {
            if info["CFBundleVersion"] != nil {
                info["version_comparison_key"] = "CFBundleVersion"
            }
        } else {
            info["version_comparison_key"] = "CFBundleShortVersionString"
        }
    } else if info["CFBundleVersion"] != nil {
        info["version_comparison_key"] = "CFBundleVersion"
    }

    if !info.keys.contains("CFBundleShortVersionString"), !info.keys.contains("CFBundleVersion") {
        // no version keys, so must be either a plist without version info
        // or just a simple file or directory
        info["type"] = "file"
        if pathIsRegularFile(itempath) || pathIsSymlink(itempath) {
            info["md5checksum"] = md5hash(file: itempath)
        }
    }
    if !info.isEmpty {
        info["path"] = itempath
    }
    return info
}

/// Extract a minimum_os_version from pkginfo installs
func getMinimumOSVersionFromInstallsApps(_ pkginfo: PlistDict) -> String? {
    if let installer_type = pkginfo["installer_type"] as? String,
       installer_type == "stage_os_installer"
    {
        // don't use the app for this
        return nil
    }
    guard let installs = pkginfo["installs"] as? [PlistDict] else {
        // no valid installs array
        return nil
    }
    var minimumOSVersions = [MunkiVersion]()
    for install in installs {
        if let version = install["minosversion"] as? String {
            minimumOSVersions.append(MunkiVersion(version))
        }
    }
    if let pkgInfoMinimumOSVersion = pkginfo["minimum_os_version"] as? String {
        minimumOSVersions.append(MunkiVersion(pkgInfoMinimumOSVersion))
    }
    return minimumOSVersions.max()?.value
}
