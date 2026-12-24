//
//  catalogdatabase.swift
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

enum CatalogError: Error {
    case dbError(description: String)
    case readError(description: String)
    case decodeError(description: String)
}

/// Indexes of catalog items, by version
typealias IndexDict = [String: [Int]]

/// The items in the "all" catalog, with tables for looking them up by the things that
/// identify an installer item
struct CatalogDatabase {
    let items: [PlistDict]
    private var hashes = [String: [Int]]()
    private var receipts = [String: IndexDict]()
    private var applications = [String: IndexDict]()
    private var installerItems = [String: IndexDict]()

    init(items: [PlistDict]) {
        self.items = items
    }

    fileprivate mutating func addToTables(_ item: PlistDict, index: Int) {
        guard item["name"] is String else {
            printStderr("WARNING: pkginfo item missing 'name': \(item)")
            return
        }
        guard let version = item["version"] as? String else {
            printStderr("WARNING: pkginfo item missing 'version': \(item)")
            return
        }
        if let hash = item["installer_item_hash"] as? String {
            hashes[hash, default: []].append(index)
        }
        if let location = item["installer_item_location"] as? String {
            let (name, version) = Self.splitInstallerItem(location)
            installerItems[name, default: [:]][version, default: []].append(index)
        }
        for receipt in item["receipts"] as? [PlistDict] ?? [] {
            if let pkgid = receipt["packageid"] as? String,
               let version = receipt["version"] as? String
            {
                receipts[pkgid, default: [:]][version, default: []].append(index)
            }
        }
        for install in item["installs"] as? [PlistDict] ?? [] {
            // should we also be pulling version from the installs item?
            if install["type"] as? String == "application",
               let path = install["path"] as? String
            {
                applications[path, default: [:]][version, default: []].append(index)
            }
        }
    }

    /// Splits "apps/Foo-1.0.pkg" into "Foo.pkg" and "1.0"
    private static func splitInstallerItem(_ location: String) -> (name: String, version: String) {
        let filename = (location as NSString).lastPathComponent as NSString
        var name = filename.deletingPathExtension
        var version = ""
        if name.contains("-") {
            (name, version) = nameAndVersion(name)
        }
        let ext = filename.pathExtension
        return (ext.isEmpty ? name : name + "." + ext, version)
    }

    /// Returns the item that best matches a new pkginfo, if there is one
    func item(matching pkginfo: PlistDict) -> PlistDict? {
        return itemWithSameHash(as: pkginfo)
            ?? itemWithSameReceipts(as: pkginfo)
            ?? itemWithSameApplication(as: pkginfo)
            ?? itemWithSameInstallerItemName(as: pkginfo)
    }

    private func itemWithSameHash(as pkginfo: PlistDict) -> PlistDict? {
        guard let hash = pkginfo["installer_item_hash"] as? String,
              let index = hashes[hash]?.first
        else {
            return nil
        }
        return items[index]
    }

    /// Returns the latest item with the same set of package ids
    private func itemWithSameReceipts(as pkginfo: PlistDict) -> PlistDict? {
        let pkgids = Self.packageIDs(pkginfo)
        guard let firstID = pkgids.first,
              let possibleMatches = receipts[firstID]
        else {
            return nil
        }
        let versions = possibleMatches.keys.sorted { MunkiVersion($0) > MunkiVersion($1) }
        let match = versions.flatMap { possibleMatches[$0] ?? [] }.first {
            Set(Self.packageIDs(items[$0])) == Set(pkgids)
        }
        return match.map { items[$0] }
    }

    private static func packageIDs(_ pkginfo: PlistDict) -> [String] {
        let receipts = pkginfo["receipts"] as? [PlistDict] ?? []
        return receipts.compactMap { $0["packageid"] }.map { $0 as? String ?? "" }
    }

    private func itemWithSameApplication(as pkginfo: PlistDict) -> PlistDict? {
        let installs = pkginfo["installs"] as? [PlistDict] ?? []
        let appPaths = installs.filter {
            $0["type"] as? String == "application"
        }.compactMap { $0["path"] as? String }
        guard let path = appPaths.first(where: { !$0.isEmpty }) else { return nil }
        return latestItem(in: applications[path])
    }

    private func itemWithSameInstallerItemName(as pkginfo: PlistDict) -> PlistDict? {
        guard let location = pkginfo["installer_item_location"] as? String else { return nil }
        return latestItem(in: installerItems[(location as NSString).lastPathComponent])
    }

    private func latestItem(in indexesByVersion: IndexDict?) -> PlistDict? {
        let latest = indexesByVersion?.max { MunkiVersion($0.key) < MunkiVersion($1.key) }
        return latest?.value.first.map { items[$0] }
    }
}

/// Builds a dictionary we use like a database to look up info
func makeCatalogDB(_ repo: Repo) async throws -> CatalogDatabase {
    let allCatalog: Data
    let catalogItems: [PlistDict]
    do {
        allCatalog = try await repo.get("catalogs/all")
    } catch let error as MunkiError {
        throw CatalogError.readError(
            description: "Could not read 'all' catalog: \(error.description)"
        )
    } catch {
        throw CatalogError.readError(
            description: "Unexpected error while attempting to read 'all' catalog: \(error)"
        )
    }

    do {
        catalogItems = try readPlist(fromData: allCatalog) as? [PlistDict] ?? [PlistDict]()
    } catch let PlistError.readError(description) {
        throw CatalogError.decodeError(
            description: "Could not decode data from catalogs/all: \(description)"
        )
    } catch {
        throw CatalogError.decodeError(
            description: "Unexpected error when decoding data from catalogs/all: \(error)"
        )
    }

    var database = CatalogDatabase(items: catalogItems)
    for (index, item) in catalogItems.enumerated() {
        database.addToTables(item, index: index)
    }
    return database
}

/// Looks through repo catalogs looking for matching pkginfo
/// Returns a pkginfo dictionary, or nil
func findMatchingPkginfo(_ repo: Repo, _ pkginfo: PlistDict) async -> PlistDict? {
    do {
        return try await makeCatalogDB(repo).item(matching: pkginfo)
    } catch let CatalogError.readError(description) {
        // couldn't get the all catalog and build a db; maybe we don't have one
        // yet because this is a new repo
        if await (try? repo.list("pkgs")) != nil {
            // definitely have pkgsinfo item
            printStderr("Could not read existing catalogs: \(description)")
        }
    } catch {
        printStderr("Could not read existing catalogs: \(error)")
    }
    return nil
}
