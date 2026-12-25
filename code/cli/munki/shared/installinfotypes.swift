//
//  installinfotypes.swift
//  munki
//
//  Created by Greg Neagle on 8/31/24.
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

/// The contents of InstallInfo.plist: what the last update check decided. AppleUpdates.plist
/// has the same form.
struct InstallInfo: PlistRecord {
    var plist: PlistDict

    init(_ plist: PlistDict) {
        self.plist = plist
    }

    var managedInstalls: [InstallInfoItem]? {
        get { records("managed_installs") }
        set { setRecords(newValue, for: "managed_installs") }
    }

    var removals: [InstallInfoItem]? {
        get { records("removals") }
        set { setRecords(newValue, for: "removals") }
    }

    var optionalInstalls: [InstallInfoItem]? {
        get { records("optional_installs") }
        set { setRecords(newValue, for: "optional_installs") }
    }

    var optionalUninstalls: [InstallInfoItem]? {
        get { records("optional_uninstalls") }
        set { setRecords(newValue, for: "optional_uninstalls") }
    }

    /// Items to install that we have no installer for
    var problemItems: [InstallInfoItem]? {
        get { records("problem_items") }
        set { setRecords(newValue, for: "problem_items") }
    }

    // MARK: names of items

    var featuredItems: [String] {
        get { strings("featured_items") ?? [] }
        set { plist["featured_items"] = newValue }
    }

    var managedUpdates: [String] {
        get { strings("managed_updates") ?? [] }
        set { plist["managed_updates"] = newValue }
    }

    var processedInstalls: [String] {
        get { strings("processed_installs") ?? [] }
        set { plist["processed_installs"] = newValue }
    }

    var processedUninstalls: [String] {
        get { strings("processed_uninstalls") ?? [] }
        set { plist["processed_uninstalls"] = newValue }
    }

    /// only in AppleUpdates.plist
    var appleUpdates: [InstallInfoItem]? { records("AppleUpdates") }
}

/// An item to install or remove, or an optional item. It has some keys of the item's pkginfo,
/// and others that the update check adds.
struct InstallInfoItem: PlistRecord {
    var plist: PlistDict

    init(_ plist: PlistDict) {
        self.plist = plist
    }

    var name: String? {
        get { string("name") }
        set { plist["name"] = newValue }
    }

    /// for messages
    var nameOrUnknown: String { name ?? "<unknown>" }
    /// for messages. An empty name counts as unknown.
    var visibleName: String { plist.getString(for: "name", fallback: "<unknown>") }
    /// The display name, or the name if there's none
    var visibleDisplayName: String { plist.getString(for: "display_name", fallback: visibleName) }

    var description: String? {
        get { string("description") }
        set { plist["description"] = newValue }
    }

    var versionToInstall: String? {
        get { string("version_to_install") }
        set { plist["version_to_install"] = newValue }
    }

    // MARK: status

    var installed: Bool {
        get { bool("installed") ?? false }
        set { plist["installed"] = newValue }
    }

    /// True only if we recorded that it isn't installed
    var isRecordedAsNotInstalled: Bool { bool("installed") == false }

    var installedVersion: String? {
        get { string("installed_version") }
        set { plist["installed_version"] = newValue }
    }

    var needsUpdate: Bool {
        get { bool("needs_update") ?? false }
        set { plist["needs_update"] = newValue }
    }

    /// There is an update, but it can't be installed now
    var updateAvailable: Bool {
        get { bool("update_available") ?? false }
        set { plist["update_available"] = newValue }
    }

    var willBeInstalled: Bool {
        get { bool("will_be_installed") ?? false }
        set { plist["will_be_installed"] = newValue }
    }

    var willBeRemoved: Bool {
        get { bool("will_be_removed") ?? false }
        set { plist["will_be_removed"] = newValue }
    }

    var uninstallable: Bool {
        get { bool("uninstallable") ?? false }
        set { plist["uninstallable"] = newValue }
    }

    /// Why it can't be installed, to show in MSC.app
    var note: String? {
        get { string("note") }
        set { plist["note"] = newValue }
    }

    /// Its download, or that of an item it requires, was put off on a low data connection
    var lowDataDeferred: Bool {
        get { bool("low_data_deferred") ?? false }
        set { plist["low_data_deferred"] = newValue }
    }

    var licensedSeatInfoAvailable: Bool {
        get { bool("licensed_seat_info_available") ?? false }
        set { plist["licensed_seat_info_available"] = newValue }
    }

    var licensedSeatsAvailable: Bool {
        get { bool("licensed_seats_available") ?? true }
        set { plist["licensed_seats_available"] = newValue }
    }

    var onDemand: Bool { bool("OnDemand") ?? false }

    var precache: Bool {
        get { bool("precache") ?? false }
        set { plist["precache"] = newValue }
    }

    var isAppleItem: Bool {
        get { bool("apple_item") ?? false }
        set { plist["apple_item"] = newValue }
    }

    // MARK: whether it can be processed now

    var unattendedInstall: Bool {
        get { bool("unattended_install") ?? false }
        set { plist["unattended_install"] = newValue }
    }

    var unattendedUninstall: Bool {
        get { bool("unattended_uninstall") ?? false }
        set { plist["unattended_uninstall"] = newValue }
    }

    var forceInstallAfterDate: Date? { plist["force_install_after_date"] as? Date }
    var restartAction: String? { string("RestartAction") }
    var restartActionForUninstall: String? { string("RestartActionForUninstall") }
    /// The names of the items this one requires or is an update for. Only lists count here.
    var prerequisites: [String] { (strings("requires") ?? []) + (strings("update_for") ?? []) }

    // MARK: installing

    /// in KB
    var installerItemSize: Int? {
        get { int("installer_item_size") }
        set { plist["installer_item_size"] = newValue }
    }

    /// in KB
    var installedSize: Int? {
        get { int("installed_size") }
        set { plist["installed_size"] = newValue }
    }

    /// The name of an installer that we have only a part of
    var partialInstallerItem: String? {
        get { string("partial_installer_item") }
        set { plist["partial_installer_item"] = newValue }
    }

    /// The installer's location in the repo. Only precache items have it.
    var installerItemLocation: String? { string("installer_item_location") }
    var installerType: String? { string("installer_type") }

    /// The name of the installer in Munki's cache
    var installerItem: String? {
        get { string("installer_item") }
        set { plist["installer_item"] = newValue }
    }

    var itemsToCopy: [ItemToCopy]? { records("items_to_copy") }
    /// The path of the package on its disk image
    var packagePath: String? { string("package_path") }
    var installerChoicesXML: [PlistDict]? { plist["installer_choices_xml"] as? [PlistDict] }
    var installerEnvironment: [String: String]? { plist["installer_environment"] as? [String: String] }
    var allowUntrusted: Bool { bool("allow_untrusted") ?? false }
    /// no longer supported
    var suppressBundleRelocation: Bool { bool("suppress_bundle_relocation") ?? false }

    var downloadKbytesPerSec: Int? {
        get { int("download_kbytes_per_sec") }
        set { plist["download_kbytes_per_sec"] = newValue }
    }

    // MARK: removing

    var uninstallMethod: String? {
        get { string("uninstall_method") }
        set { plist["uninstall_method"] = newValue }
    }

    /// The name of the uninstall package in Munki's cache
    var uninstallerItem: String? {
        get { string("uninstaller_item") }
        set { plist["uninstaller_item"] = newValue }
    }

    /// The receipts of the packages to remove
    var packages: [String]? {
        get { strings("packages") }
        set { plist["packages"] = newValue }
    }

    var itemsToRemove: [ItemToCopy]? { records("items_to_remove") }
}
