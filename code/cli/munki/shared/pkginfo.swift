//
//  pkginfo.swift
//  munki
//
//  Copyright 2026 The Munki Project. All rights reserved.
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

/// A typed view of a dictionary from a property list.
///
/// The dictionary itself is kept, so keys we don't know about survive when it's written or
/// copied. A property is nil if its key is missing or has a value of another type. Repos
/// contain both, so neither is an error.
protocol PlistRecord: ExpressibleByDictionaryLiteral where Key == String, Value == Any {
    var plist: PlistDict { get set }
    init(_ plist: PlistDict)
}

extension PlistRecord {
    init() {
        self.init([:])
    }

    init(dictionaryLiteral elements: (String, Any)...) {
        self.init(PlistDict(elements, uniquingKeysWith: { _, last in last }))
    }

    /// The value as it is in the property list. Use this to copy keys, or for keys that have
    /// no property.
    subscript(key: String) -> Any? {
        get { plist[key] }
        set { plist[key] = newValue }
    }

    /// nil if the key is missing or its value isn't a string. The others work the same way.
    func string(_ key: String) -> String? {
        return plist[key] as? String
    }

    func int(_ key: String) -> Int? {
        return plist[key] as? Int
    }

    func bool(_ key: String) -> Bool? {
        return plist[key] as? Bool
    }

    /// nil if the string is empty, too
    func nonEmptyString(_ key: String) -> String? {
        guard let value = string(key), !value.isEmpty else { return nil }
        return value
    }

    /// nil if any item in the list isn't a string
    func strings(_ key: String) -> [String]? {
        return plist[key] as? [String]
    }

    /// nil if any item in the list isn't a dictionary
    func records<Record: PlistRecord>(_ key: String) -> [Record]? {
        return (plist[key] as? [PlistDict])?.map { Record($0) }
    }

    /// Stores the dictionaries of the records. nil removes the key.
    mutating func setRecords(_ records: [some PlistRecord]?, for key: String) {
        plist[key] = records?.plists
    }

    /// Adds a record to the end of a list, which becomes a new one if it is missing or invalid
    mutating func append(_ record: some PlistRecord, to key: String) {
        plist[key] = (plist[key] as? [PlistDict] ?? []) + [record.plist]
    }
}

extension Sequence where Element: PlistRecord {
    /// The dictionaries of the records, for a property list or our report
    var plists: [PlistDict] { map(\.plist) }
}

/// An item in a catalog, or a pkginfo file
struct PkgInfo: PlistRecord {
    var plist: PlistDict

    init(_ plist: PlistDict) {
        self.plist = plist
    }

    var name: String? { string("name") }
    var version: String? { string("version") }

    /// for messages
    var nameOrUnknown: String { name ?? "<unknown>" }
    /// for messages
    var versionOrUnknown: String { version ?? "<unknown>" }

    // MARK: how it is shown, and where it is in the repo

    var displayName: String? { string("display_name") }
    /// nil if it is empty, too
    var iconName: String? { nonEmptyString("icon_name") }
    var catalogs: [String]? { strings("catalogs") }

    // MARK: relations to other items

    /// The names of the items that must be installed before this one. This should be a list,
    /// but some admins use a single string.
    var requiredItemNames: [String] { requires ?? string("requires").map { [$0] } ?? [] }
    /// Only a list. A single string gives nil.
    var requires: [String]? { strings("requires") }
    /// The names of the items that this one is an update for. This should be a list, but some
    /// admins use a single string.
    var updateFor: [String] { string("update_for").map { [$0] } ?? strings("update_for") ?? [] }
    var autoremove: Bool { bool("autoremove") ?? false }

    // MARK: which machines can use it

    var minimumMunkiVersion: String? { string("minimum_munki_version") }
    var minimumOSVersion: String? { string("minimum_os_version") }
    var maximumOSVersion: String? { string("maximum_os_version") }
    var supportedArchitectures: [String]? { strings("supported_architectures") }
    var installableCondition: String? { string("installable_condition") }

    // MARK: how to tell if it is installed

    var onDemand: Bool { bool("OnDemand") ?? false }
    var installcheckScript: String? { string("installcheck_script") }
    var uninstallcheckScript: String? { string("uninstallcheck_script") }
    var versionScript: String? { string("version_script") }
    var installs: [InstallsItem]? { records("installs") }
    var receipts: [Receipt]? { records("receipts") }

    // MARK: installing

    var installerType: String? { string("installer_type") }
    var installerItemLocation: String? { string("installer_item_location") }
    var installerItemHash: String? { string("installer_item_hash") }
    /// in KB
    var installerItemSize: Int? { int("installer_item_size") }
    /// in KB
    var installedSize: Int? { int("installed_size") }
    /// where the package is on its disk image
    var packagePath: String? { string("package_path") }
    /// what copy_from_dmg copies
    var itemsToCopy: [ItemToCopy]? { records("items_to_copy") }
    /// the installer's URL, in place of its location in the repo
    var packageCompleteURL: String? { string("PackageCompleteURL") }
    /// the URL to add the installer's location to, in place of the repo's
    var packageURL: String? { string("PackageURL") }
    var forceInstallAfterDate: Date? { plist["force_install_after_date"] as? Date }
    var downloadOnLowData: String? { string("download_on_low_data") }
    var precache: Bool { bool("precache") ?? false }
    var restartAction: String { string("RestartAction") ?? "None" }
    /// forced_install is an old name for the same key
    var unattendedInstall: Bool { bool("unattended_install") ?? false || bool("forced_install") ?? false }

    // MARK: removing

    var uninstallable: Bool { bool("uninstallable") ?? false }
    /// empty if there is none
    var uninstallMethod: String { string("uninstall_method") ?? "" }
    var uninstallScript: String? { string("uninstall_script") }
    var uninstallerItemLocation: String? { string("uninstaller_item_location") }
    /// in KB
    var uninstallerItemSize: Int? { int("uninstaller_item_size") }
    /// forced_uninstall is an old name for the same key
    var unattendedUninstall: Bool { bool("unattended_uninstall") ?? false || bool("forced_uninstall") ?? false }
}

/// An item in the `installs` list of a pkginfo: something on disk that shows whether the
/// software is installed
struct InstallsItem: PlistRecord {
    var plist: PlistDict

    init(_ plist: PlistDict) {
        self.plist = plist
    }

    var type: String? { string("type") }
    var path: String? {
        get { string("path") }
        set { plist["path"] = newValue }
    }

    var bundleIdentifier: String? { string("CFBundleIdentifier") }
    var bundleName: String? { string("CFBundleName") }
    var md5checksum: String? { string("md5checksum") }
    var minimumUpdateVersion: String? { string("minimum_update_version") }
    /// The oldest macOS that the software runs on
    var minimumOSVersion: String? { string("minosversion") }

    /// True if the item says which key has the version
    var hasVersionComparisonKey: Bool { plist["version_comparison_key"] != nil }
    /// The key that has the version, both here and in the software's Info.plist
    var versionComparisonKey: String { string("version_comparison_key") ?? "CFBundleShortVersionString" }
    /// The version to compare with
    var version: String? { string(versionComparisonKey) }
    var bundleShortVersion: String? { string("CFBundleShortVersionString") }
}

/// Something to copy from a disk image, or to remove if it was copied before
struct ItemToCopy: PlistRecord {
    var plist: PlistDict

    init(_ plist: PlistDict) {
        self.plist = plist
    }

    var sourceItem: String? { string("source_item") }
    /// The directory to copy to
    var destinationPath: String? { string("destination_path") }
    /// The new name, or the full path if there's no destination path
    var destinationItem: String? { string("destination_item") }
    var user: String { string("user") ?? "root" }
    var group: String { string("group") ?? "admin" }
    /// as for chmod
    var mode: String { string("mode") ?? "o-w,go+rX" }
}

/// An item in the `receipts` list of a pkginfo
struct Receipt: PlistRecord {
    var plist: PlistDict

    init(_ plist: PlistDict) {
        self.plist = plist
    }

    var packageid: String? { string("packageid") }
    var version: String? { string("version") }
    /// in KB. nil for a package that installs no files.
    var installedSize: Int? { int("installed_size") }
    /// Only while we read a package's metadata. A pkginfo has its own.
    var minimumOSVersion: String? { string("minimum_os_version") }
    /// True if it doesn't matter whether this one is installed
    var optional: Bool { bool("optional") ?? false }
}
