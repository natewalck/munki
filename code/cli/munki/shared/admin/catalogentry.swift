//
//  catalogentry.swift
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

/// The pkgs in a repo, indexed so that looking one up doesn't mean searching the whole list
struct RepoPkgsIndex: Sendable {
    private let pkgs: Set<String>
    private let pkgsByLowercasedName: [String: String]

    init(_ pkgsList: [String]) {
        pkgs = Set(pkgsList)
        pkgsByLowercasedName = Dictionary(
            pkgsList.map { ($0.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    enum Match: Equatable {
        case exact
        case differentCase(String)
        case missing
    }

    func find(_ pkg: String) -> Match {
        if pkgs.contains(pkg) {
            return .exact
        }
        if let match = pkgsByLowercasedName[pkg.lowercased()] {
            return .differentCase(match)
        }
        return .missing
    }
}

/// What one pkginfo file contributes to the catalogs, and what we have to say about it
struct CatalogEntry: Sendable {
    let identifier: String
    /// The names of the catalogs this item belongs to, not counting "all"
    var catalogs = [String]()
    /// The item's XML, or why it could not be made. nil if this item should not be
    /// in any catalog.
    var encodedItem: Result<Data, PlistError>?
    var messages = [String]()
    var warnings = [String]()
    var errors = [String]()

    init(identifier: String) {
        self.identifier = identifier
    }
}

/// Turns pkginfo files into catalog entries.
///
/// `@unchecked Sendable` because Repo isn't Sendable. See maxConcurrentReads.
struct CatalogEntryBuilder: @unchecked Sendable {
    let repo: Repo
    let options: MakeCatalogOptions
    let pkgs: RepoPkgsIndex
    let encoder: CatalogEncoder

    /// Reads and checks a pkginfo file
    func entry(forPkginfoNamed pkginfoName: String) async -> CatalogEntry {
        var entry = CatalogEntry(identifier: "pkgsinfo/" + pkginfoName)
        var pkginfo: PlistDict
        do {
            let data = try await repo.get(entry.identifier)
            pkginfo = try readPlist(fromData: data) as? PlistDict ?? PlistDict()
        } catch {
            entry.errors.append("Unexpected error reading \(entry.identifier): \(error)")
            return entry
        }
        guard pkginfo["name"] != nil else {
            entry.warnings.append("WARNING: \(entry.identifier) is missing name key")
            return entry
        }

        // don't copy admin notes to catalogs, or any keys that start with "_".
        // Every other key is copied, including ones we don't recognize.
        pkginfo = pkginfo.filter { $0.key != "notes" && !$0.key.hasPrefix("_") }

        // checked even with --skip-pkg-check, which is about installer items
        for warning in deploymentWarnings(pkginfo["deployment"]) {
            entry.warnings.append("WARNING: \(entry.identifier) \(warning)")
        }
        if !options.skipPkgCheck {
            let verified = await verify(pkginfo, entry: &entry)
            if !verified, !options.force {
                // Skip this pkginfo unless we're running with force flag
                return entry
            }
        }

        addCatalogs(from: pkginfo, to: &entry)
        do {
            entry.encodedItem = try .success(encoder.encodeItem(pkginfo))
        } catch let error as PlistError {
            entry.encodedItem = .failure(error)
        } catch {
            entry.encodedItem = .failure(.writeError(description: "\(error)"))
        }
        return entry
    }

    private func addCatalogs(from pkginfo: PlistDict, to entry: inout CatalogEntry) {
        guard let catalogs = pkginfo["catalogs"] as? [String] else {
            entry.warnings.append("WARNING: \(entry.identifier) has no catalogs array!")
            return
        }
        if catalogs.isEmpty {
            entry.warnings.append("WARNING: \(entry.identifier) has an empty catalogs array!")
        }
        entry.catalogs = catalogs
        if options.verbose {
            entry.messages += catalogs.map { "Adding \(entry.identifier) to \($0)..." }
        }
    }

    /// Returns true if referenced installer items are present, false otherwise.
    /// Adds any warnings to the entry.
    private func verify(_ pkginfo: PlistDict, entry: inout CatalogEntry) async -> Bool {
        if let downloadOnLowData = pkginfo["download_on_low_data"] as? String,
           !["auto", "always", "never"].contains(downloadOnLowData)
        {
            entry.warnings.append(
                "WARNING: \(entry.identifier) has an invalid download_on_low_data value: \(downloadOnLowData). Valid values are auto, always, never."
            )
        }
        if hasNoInstallerItemInRepo(pkginfo) {
            return true
        }

        let installerItem = pkginfo["installer_item_location"] as? String ?? ""
        switch verifyItemExists(installerItem, kind: "installer", entry: &entry) {
        case .missing:
            return false
        case .differentCase:
            break
        case .exact:
            if options.checkHashes,
               let expectedHash = pkginfo["installer_item_hash"] as? String,
               await !verifyHash(of: installerItem, expectedHash: expectedHash, entry: &entry)
            {
                return false
            }
        }

        if let uninstallerItem = pkginfo["uninstaller_item_location"] as? String,
           verifyItemExists(uninstallerItem, kind: "uninstaller", entry: &entry) == .missing
        {
            return false
        }
        return true
    }

    /// Returns true if this type of item has no installer item, or if the installer item
    /// may be on a different server
    private func hasNoInstallerItemInRepo(_ pkginfo: PlistDict) -> Bool {
        if let installerType = pkginfo["installer_type"] as? String,
           ["nopkg", "apple_update_metadata"].contains(installerType)
        {
            return true
        }
        return ["PackageCompleteURL", "PackageURL"].contains {
            !(pkginfo[$0] as? String ?? "").isEmpty
        }
    }

    /// Looks for an installer or uninstaller item in the repo's pkgs.
    /// `kind` is "installer" or "uninstaller".
    private func verifyItemExists(
        _ location: String, kind: String, entry: inout CatalogEntry
    ) -> RepoPkgsIndex.Match {
        if location.isEmpty {
            entry.warnings.append(
                "WARNING: empty or invalid \(kind)_item_location in \(entry.identifier)"
            )
            return .missing
        }
        let match = pkgs.find(location)
        switch match {
        case .exact:
            break
        case let .differentCase(actualLocation):
            entry.warnings.append(
                "WARNING: \(entry.identifier) refers to \(kind) item: \(location). The pathname of the item in the repo has different case: \(actualLocation). This may cause issues depending on the case-sensitivity of the underlying filesystem."
            )
        case .missing:
            entry.warnings.append(
                "WARNING: \(entry.identifier) refers to missing \(kind) item: \(location)"
            )
        }
        return match
    }

    /// Returns true if the installer item's actual hash is the one its pkginfo gives
    private func verifyHash(
        of installerItem: String, expectedHash: String, entry: inout CatalogEntry
    ) async -> Bool {
        if options.verbose {
            entry.messages.append("Verifying hash match for \(installerItem)...")
        }
        do {
            let actualHash = try await repoItemHash(repo, "pkgs/" + installerItem)
            if actualHash == expectedHash {
                return true
            }
            entry.warnings.append("WARNING: \(entry.identifier) installer_item_hash (\(expectedHash)) does not match actual file hash (\(actualHash))")
        } catch let error as MunkiError {
            entry.warnings.append("WARNING: error reading \(installerItem) to verify hash for \(entry.identifier): \(error.description)")
        } catch {
            entry.warnings.append("WARNING: Unexpected error reading \(installerItem) to verify hash for \(entry.identifier): \(error)")
        }
        return false
    }
}

/// Returns the SHA-256 hash of an item in the repo
func repoItemHash(_ repo: Repo, _ identifier: String) async throws -> String {
    // hashing a file is more memory efficient than getting all its data first
    if let filepath = repo.pathFor(identifier) {
        return sha256hash(file: filepath)
    }
    return try await sha256hash(data: repo.get(identifier))
}
