//
//  repopkginfo.swift
//  munki
//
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

/// The keys in a manifest that list items
private let manifestItemKeys = [
    "managed_installs", "managed_uninstalls", "managed_updates",
    "optional_installs", "optional_uninstalls",
]

/// pkginfo items that differ in any of these are different variants of the software
private let variantKeys = [
    "name",
    "catalogs",
    "minimum_munki_version",
    "minimum_os_version",
    "maximum_os_version",
    "supported_architectures",
    "installable_condition",
]

/// An item name as it appears in a manifest or in a pkginfo's `requires` or `update_for`.
/// `version` is empty unless the reference is in "Foo-1.0" format.
struct ItemReference: Hashable, Sendable {
    let name: String
    let version: String

    init(name: String, version: String) {
        self.name = name
        self.version = version
    }

    init(_ reference: String) {
        (name, version) = nameAndVersion(reference, onlySplitOnHyphens: true)
    }

    /// Returns the items listed in a manifest, including those in its conditional_items,
    /// which can be nested to any depth
    static func all(inManifest manifest: PlistDict) -> [ItemReference] {
        let items = manifestItemKeys.flatMap { manifest[$0] as? [String] ?? [] }.map { ItemReference($0) }
        let conditionalItems = manifest["conditional_items"] as? [PlistDict] ?? []
        return items + conditionalItems.flatMap { all(inManifest: $0) }
    }
}

/// What repoclean needs to know about a pkginfo item
struct RepoPkginfo: Sendable {
    let identifier: String
    let name: String
    let version: String
    /// Identifies the group of items that this is one version of. This is also what we
    /// show the admin as the description of that group.
    let variant: String
    let requires: [ItemReference]
    let updateFor: [ItemReference]
    /// Machines may still need older versions while an item's deployment is unfinished
    let hasUnfinishedDeployment: Bool
    /// Size in bytes of the pkginfo file
    let size: Int
    /// Location and size in bytes of the installer and uninstaller items, if any
    let pkgs: [(path: String, size: Int)]

    /// Returns nil if the pkginfo is missing its name or version.
    /// Deployments are judged as of `deploymentDate`.
    init?(_ pkginfo: PlistDict, identifier: String, size: Int, deploymentDate: Date) {
        guard let name = pkginfo["name"] as? String,
              let version = pkginfo["version"] as? String
        else {
            return nil
        }
        self.identifier = identifier
        self.name = name
        self.version = version
        self.size = size
        variant = Self.variant(of: pkginfo)
        requires = Self.references(pkginfo["requires"])
        updateFor = Self.references(pkginfo["update_for"])
        hasUnfinishedDeployment = deploymentIsUnfinished(pkginfo["deployment"], now: deploymentDate)
        pkgs = ["installer_item", "uninstaller_item"].compactMap { kind in
            guard let path = pkginfo["\(kind)_location"] as? String, !path.isEmpty else {
                return nil
            }
            return (path, (pkginfo["\(kind)_size"] as? Int ?? 0) * 1024)
        }
    }

    /// Admins may define a string instead of an array of strings
    private static func references(_ value: Any?) -> [ItemReference] {
        let names = value as? [String] ?? (value as? String).map { [$0] } ?? []
        return names.map { ItemReference($0) }
    }

    private static func variant(of pkginfo: PlistDict) -> String {
        var lines = [String]()
        for key in variantKeys {
            if let value = pkginfo[key] as? String, !value.isEmpty {
                lines.append("\(key): \(value)")
            } else if let value = pkginfo[key] as? [String], !value.isEmpty {
                lines.append("\(key): \(value.sorted().joined(separator: ", "))")
            }
        }
        if pkginfo["uninstall_method"] as? String == "removepackages",
           let receipts = pkginfo["receipts"] as? [PlistDict]
        {
            let pkgIDs = receipts.compactMap { $0["packageid"] as? String }.filter { !$0.isEmpty }
            lines.append("receipts: \(pkgIDs.sorted().joined(separator: ", "))")
        }
        return lines.joined(separator: "\n")
    }
}
