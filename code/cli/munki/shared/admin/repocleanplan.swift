//
//  repocleanplan.swift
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

/// What repoclean learns from a repo's manifests, pkgsinfo and pkgs
struct RepoInventory {
    /// Names of items in manifests, and of the items they require or that update them
    var manifestItems = Set<String>()
    var manifestItemsWithVersions = Set<ItemReference>()
    /// Specific versions required by other pkginfo items
    var requiredItemsWithVersions = Set<ItemReference>()
    /// pkginfo items by variant, then by version
    var variants = [String: [String: [RepoPkginfo]]]()
    var pkginfoCount = 0
    var referencedPkgs = Set<String>()
    var orphanedPkgs = [String]()

    mutating func addManifestItems(_ items: [ItemReference]) {
        for item in items {
            manifestItems.insert(item.name)
            // we need to note "Foo-1.0" style items so the specific
            // referenced version is not deleted
            if !item.version.isEmpty {
                manifestItemsWithVersions.insert(item)
            }
        }
    }

    /// Call this only after adding the items in every manifest
    mutating func addPkginfo(_ item: RepoPkginfo) {
        referencedPkgs.formUnion(item.pkgs.map(\.path))
        for requiredItem in item.requires {
            if !requiredItem.version.isEmpty {
                requiredItemsWithVersions.insert(requiredItem)
            }
            // if this item is in a manifest, then anything it requires
            // should be treated as if it, too, is in a manifest.
            if manifestItems.contains(item.name) {
                manifestItems.insert(requiredItem.name)
            }
        }
        // if this is an update_for an item that is in a manifest, it should be
        // treated as if it, too, is in a manifest
        if item.updateFor.contains(where: { manifestItems.contains($0.name) }) {
            manifestItems.insert(item.name)
        }
        variants[item.variant, default: [:]][item.version, default: []].append(item)
        pkginfoCount += 1
    }

    /// Call this only after adding all the pkginfo items
    mutating func addPkgs(_ pkgsList: [String]) {
        orphanedPkgs += pkgsList.filter { !referencedPkgs.contains($0) }
    }
}

/// What to keep and what to delete
struct RepoCleanPlan {
    enum Decision {
        case requiredByManifest
        case requiredByPkginfo
        case keep
        case delete
    }

    /// The items that share a version number within a variant. Usually there is just one.
    struct Version {
        let version: String
        let items: [RepoPkginfo]
        let decision: Decision
    }

    struct Variant {
        let description: String
        let isInManifests: Bool
        /// Latest version first
        let versions: [Version]
    }

    let variants: [Variant]
    let itemsToDelete: [RepoPkginfo]
    let orphanedPkgs: [String]
    /// pkgs used by items we're keeping. Items we're deleting may use them too.
    private let pkgsToKeep: Set<String>

    /// Keeps the latest `keep` versions of each variant, and any others still needed
    init(inventory: RepoInventory, keep: Int) {
        variants = inventory.variants.sorted { $0.key < $1.key }.map { description, itemsByVersion in
            Self.variant(description, itemsByVersion, inventory: inventory, keep: keep)
        }
        let versions = variants.flatMap(\.versions)
        itemsToDelete = versions.filter { $0.decision == .delete }.flatMap(\.items)
        pkgsToKeep = Set(
            versions.filter { $0.decision != .delete }.flatMap(\.items).flatMap(\.pkgs).map(\.path)
        )
        orphanedPkgs = inventory.orphanedPkgs
    }

    var isEmpty: Bool {
        return itemsToDelete.isEmpty && orphanedPkgs.isEmpty
    }

    /// Returns the installer and uninstaller items that should be deleted along with an item
    func pkgsToDelete(with item: RepoPkginfo) -> [(path: String, size: Int)] {
        return item.pkgs.filter { !pkgsToKeep.contains($0.path) }
    }

    private static func variant(
        _ description: String,
        _ itemsByVersion: [String: [RepoPkginfo]],
        inventory: RepoInventory,
        keep: Int
    ) -> Variant {
        // every item in a variant has the same name
        let name = itemsByVersion.values.first?.first?.name ?? ""
        var finishedCount = 0
        let versions = itemsByVersion.sorted { isLater($0.key, than: $1.key) }.map { version, items in
            // machines not yet eligible for a version still need older ones, so an
            // unfinished deployment is kept and doesn't count toward the number to keep
            let isUnfinished = items.contains(where: \.hasUnfinishedDeployment)
            if !isUnfinished {
                finishedCount += 1
            }
            let reference = ItemReference(name: name, version: version)
            let decision: Decision = if inventory.manifestItemsWithVersions.contains(reference) {
                .requiredByManifest
            } else if inventory.requiredItemsWithVersions.contains(reference) {
                .requiredByPkginfo
            } else if isUnfinished || finishedCount <= keep {
                .keep
            } else {
                .delete
            }
            return Version(version: version, items: items, decision: decision)
        }
        return Variant(
            description: description,
            isInManifests: inventory.manifestItems.contains(name),
            versions: versions
        )
    }

    /// Versions like "1.0" and "1.0.0" compare as equal. Comparing their text as well
    /// means we always choose the same one to delete.
    private static func isLater(_ version: String, than other: String) -> Bool {
        switch MunkiVersion.compare(version, other) {
        case .orderedDescending:
            return true
        case .orderedAscending:
            return false
        case .orderedSame:
            return version > other
        }
    }
}
