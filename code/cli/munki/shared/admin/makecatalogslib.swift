//
//  makecatalogslib.swift
//  munki
//
//  Created by Greg Neagle on 6/27/24.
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

enum MakeCatalogsError: Error {
    case PkginfoAccessError(description: String)
    case CatalogWriteError(description: String)
}

struct MakeCatalogOptions: Sendable {
    var skipPkgCheck: Bool = false
    var force: Bool = false
    var verbose: Bool = false
    var checkHashes: Bool = false
}

/// Struct that handles building catalogs
struct CatalogsMaker {
    let repo: Repo
    let options: MakeCatalogOptions
    let pkgsinfoList: [String]
    let pkgsList: [String]
    private(set) var errors = [String]()
    private(set) var warnings = [String]()
    /// The encoded items in each catalog, by catalog name
    private var catalogs = [String: [Result<Data, PlistError>]]()

    init(repo: Repo,
         options: MakeCatalogOptions = MakeCatalogOptions()) async throws
    {
        self.repo = repo
        self.options = options
        pkgsinfoList = try await Self.list("pkgsinfo", in: repo)
        pkgsList = try await Self.list("pkgs", in: repo)
    }

    /// Returns a list of identifiers for the items of this kind
    private static func list(_ kind: String, in repo: Repo) async throws -> [String] {
        do {
            return try await repo.list(kind)
        } catch is MunkiError {
            throw MakeCatalogsError.PkginfoAccessError(
                description: "Error getting list of \(kind) items"
            )
        }
    }

    /// Assembles all pkginfo files into catalogs.
    /// User calling this needs to be able to write to the repo/catalogs directory.
    /// Anything that went wrong is in `errors` and `warnings` afterwards.
    mutating func makecatalogs() async {
        do {
            let encoder = try CatalogEncoder()
            await processPkgsinfo(encoder: encoder)
            // clean up old catalogs no longer needed
            await cleanupCatalogs()
            await writeCatalogs(encoder: encoder)
        } catch {
            errors.append("Could not serialize catalogs: \(error.localizedDescription)")
        }
        await writeIconHashes()
    }

    /// Processes pkginfo files and updates catalogs, errors and warnings
    private mutating func processPkgsinfo(encoder: CatalogEncoder) async {
        catalogs["all"] = []
        let builder = CatalogEntryBuilder(
            repo: repo,
            options: options,
            pkgs: RepoPkgsIndex(pkgsList),
            encoder: encoder
        )
        let names = pkgsinfoList
        await forEachInOrder(count: names.count, width: maxConcurrentReads(repo)) { index in
            await builder.entry(forPkginfoNamed: names[index])
        } consume: { entry in
            add(entry)
        }
        warnAboutSimilarCatalogNames()
    }

    /// Adds an entry to the relevant catalogs
    private mutating func add(_ entry: CatalogEntry) {
        for message in entry.messages {
            print(message)
        }
        warnings += entry.warnings
        errors += entry.errors
        guard let encodedItem = entry.encodedItem else { return }
        for catalog in ["all"] + entry.catalogs {
            catalogs[catalog, default: []].append(encodedItem)
        }
    }

    /// Looks for catalog names that differ only in case
    private mutating func warnAboutSimilarCatalogNames() {
        let namesByLowercasedName = Dictionary(grouping: catalogs.keys) { $0.lowercased() }
        let similarNames = namesByLowercasedName.values.filter { $0.count > 1 }.flatMap { $0 }.sorted()
        if !similarNames.isEmpty {
            warnings.append(
                "WARNING: There are catalogs with names that differ only by case. " +
                    "This may cause issues depending on the case-sensitivity of the " +
                    "underlying filesystem: \(similarNames)"
            )
        }
    }

    /// Clear out old catalogs
    private mutating func cleanupCatalogs() async {
        do {
            for catalogName in try await repo.list("catalogs") where catalogs[catalogName] == nil {
                do {
                    try await repo.delete("catalogs/" + catalogName)
                } catch {
                    errors.append("Could not delete catalog \(catalogName): \(error)")
                }
            }
        } catch {
            errors.append("Could not get list of current catalogs to clean up: \(error)")
        }
    }

    /// Writes the new catalogs to the repo
    private mutating func writeCatalogs(encoder: CatalogEncoder) async {
        for (name, encodedItems) in catalogs.sorted(by: { $0.key < $1.key }) {
            let catalogIdentifier = "catalogs/" + name
            do {
                let items = try encodedItems.map { try $0.get() }
                try await repo.put(catalogIdentifier, content: encoder.catalog(fromEncodedItems: items))
                if options.verbose {
                    print("Created \(catalogIdentifier)...")
                }
            } catch let PlistError.writeError(description) {
                errors.append("Could not serialize catalog \(name): \(description)")
            } catch let error as MunkiError {
                errors.append("Failed to create catalog \(name): \(error.description)")
            } catch {
                errors.append("Unexpected error creating catalog \(name): \(error)")
            }
        }
    }

    /// Writes the hashes of our repo icons to the repo
    private mutating func writeIconHashes() async {
        let iconHashes = await hashIcons()
        if iconHashes.isEmpty {
            return
        }
        let iconHashesIdentifier = "icons/_icon_hashes.plist"
        do {
            try await repo.put(iconHashesIdentifier, content: plistToData(iconHashes))
            if options.verbose {
                print("Created \(iconHashesIdentifier)...")
            }
        } catch let PlistError.writeError(description) {
            errors.append("Could not serialize icon hashes: \(description)")
        } catch let error as MunkiError {
            errors.append("Failed to create \(iconHashesIdentifier): \(error.description)")
        } catch {
            errors.append("Unexpected error creating \(iconHashesIdentifier): \(error)")
        }
    }

    /// Builds a dictionary containing hashes for all our repo icons
    private mutating func hashIcons() async -> [String: String] {
        if options.verbose {
            print("Getting list of icons...")
        }
        guard var iconList = try? await repo.list("icons") else {
            return [:]
        }
        // remove plist of hashes from the list
        if let index = iconList.firstIndex(of: "_icon_hashes.plist") {
            iconList.remove(at: index)
        }

        let icons = iconList
        let hasher = IconHasher(repo: repo)
        var iconHashes = [String: String]()
        await forEachInOrder(count: icons.count, width: maxConcurrentReads(repo)) { index in
            await (icon: icons[index], result: hasher.hash(icon: icons[index]))
        } consume: { icon, result in
            if options.verbose {
                print("Hashing \(icon)...")
            }
            switch result {
            case let .success(hash):
                iconHashes[icon] = hash
            case let .failure(error as MunkiError):
                errors.append("Error reading icons/\(icon): \(error.description)")
            case let .failure(error):
                errors.append("Unexpected error reading icons/\(icon): \(error)")
            }
        }
        return iconHashes
    }
}

/// `@unchecked Sendable` for the same reason as CatalogEntryBuilder
private struct IconHasher: @unchecked Sendable {
    let repo: Repo

    func hash(icon: String) async -> Result<String, Error> {
        do {
            return try await .success(repoItemHash(repo, "icons/" + icon))
        } catch {
            return .failure(error)
        }
    }
}
