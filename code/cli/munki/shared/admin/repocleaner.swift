//
//  repocleaner.swift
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

struct RepoCleanOptions {
    var showAll = false
    var auto = false
    var keep = 2
    var repoURL: String
    var plugin = "FileRepo"
}

/// Encapsulates our repo cleaning logic
struct RepoCleaner {
    let repo: Repo
    let options: RepoCleanOptions
    private var errors = [String]()

    init(repo: Repo, options: RepoCleanOptions) {
        self.repo = repo
        self.options = options
    }

    ///  Clean our repo!
    mutating func clean() async {
        let inventory = await takeInventory()
        let plan = RepoCleanPlan(inventory: inventory, keep: options.keep)
        printReport(plan, pkginfoCount: inventory.pkginfoCount)
        if plan.isEmpty {
            return
        }
        print()
        if options.auto {
            print("Auto mode selected, deleting pkginfo and pkg items marked as [to be DELETED]")
        } else if !confirmDeletion() {
            return
        }
        await deleteItems(plan)
        await makeCatalogs()
    }

    // MARK: examining the repo

    /// Examines all the manifests, pkginfo files and pkgs in the repo
    mutating func takeInventory() async -> RepoInventory {
        var inventory = RepoInventory()
        print("Analyzing manifest files...")
        await analyzeManifests(&inventory)
        print("Analyzing pkginfo files...")
        await analyzePkgsinfo(&inventory)
        print("Analyzing installer items...")
        await inventory.addPkgs(list("pkgs"))
        return inventory
    }

    private mutating func list(_ kind: String) async -> [String] {
        do {
            return try await repo.list(kind)
        } catch {
            errors.append("Repo error getting list of \(kind): \(error.localizedDescription)")
            return []
        }
    }

    private mutating func analyzeManifests(_ inventory: inout RepoInventory) async {
        let names = await list("manifests")
        let reader = RepoReader(repo: repo)
        await forEachInOrder(count: names.count, width: maxConcurrentReads(repo)) { index in
            await reader.itemReferences(inManifestNamed: names[index])
        } consume: { result in
            switch result {
            case let .success(items):
                inventory.addManifestItems(items)
            case let .failure(error):
                errors.append(error.description)
            }
        }
    }

    private mutating func analyzePkgsinfo(_ inventory: inout RepoInventory) async {
        // A day's margin covers time zones, since a deployment's dates are local time.
        let aDayAgo = Date().addingTimeInterval(-24 * 60 * 60)
        let names = await list("pkgsinfo")
        let reader = RepoReader(repo: repo)
        await forEachInOrder(count: names.count, width: maxConcurrentReads(repo)) { index in
            await reader.pkginfo(named: names[index], deploymentDate: aDayAgo)
        } consume: { result in
            switch result {
            case let .success(item):
                inventory.addPkginfo(item)
            case let .failure(error):
                errors.append(error.description)
            }
        }
    }

    // MARK: reporting

    private func printReport(_ plan: RepoCleanPlan, pkginfoCount: Int) {
        for variant in plan.variants where options.showAll || variant.versions.count > options.keep {
            printVariant(variant)
        }
        if !plan.orphanedPkgs.isEmpty {
            print("The following pkgs are not referred to by any pkginfo item:")
            for pkg in plan.orphanedPkgs {
                print("\t\(pkg)")
            }
        }

        let pkgsToDelete = plan.itemsToDelete.flatMap { plan.pkgsToDelete(with: $0) }
        let pkginfoSize = plan.itemsToDelete.reduce(0) { $0 + $1.size }
        let pkgSize = pkgsToDelete.reduce(0) { $0 + $1.size }
        print("Total pkginfo items:     \(pkginfoCount)")
        print("Item variants:           \(plan.variants.count)")
        print("pkginfo items to delete: \(plan.itemsToDelete.count)")
        print("pkgs to delete:          \(plan.orphanedPkgs.count + pkgsToDelete.count)")
        print("pkginfo space savings:   \(humanReadable(pkginfoSize))")
        print("pkg space savings:       \(humanReadable(pkgSize))")
        if !plan.orphanedPkgs.isEmpty {
            print("                         (Unknown additional pkg space savings from \(plan.orphanedPkgs.count) orphaned pkgs)")
        }
        if !errors.isEmpty {
            printStderr("\nErrors encountered when processing repo:\n")
            for error in errors {
                printStderr(error)
            }
        }
    }

    private func printVariant(_ variant: RepoCleanPlan.Variant) {
        print(variant.description)
        if !variant.isInManifests {
            print("[not in any manifests]")
        }
        print("versions:")
        for version in variant.versions {
            let note = switch version.decision {
            case .requiredByManifest: "(REQUIRED by a manifest)"
            case .requiredByPkginfo: "(REQUIRED by another pkginfo item)"
            case .keep: ""
            case .delete: "[to be DELETED]"
            }
            if version.items.count == 1 {
                print("    ", version.version, "(\(version.items[0].identifier)) \(note)")
                continue
            }
            print("    ", version.version, "(multiple items share this version number) \(note)")
            for item in version.items {
                print("    ", String(repeating: " ", count: version.version.count), "(\(item.identifier))")
            }
        }
        print()
    }

    // MARK: making changes

    private func confirmDeletion() -> Bool {
        for question in [
            "Delete pkginfo and pkg items marked as [to be DELETED]? WARNING: This action cannot be undone.",
            "Are you sure? This action cannot be undone.",
        ] {
            print("\(question) [y/N] ", terminator: "")
            guard let answer = readLine(), answer.lowercased().hasPrefix("y") else {
                return false
            }
        }
        return true
    }

    /// Deletes items from the repo
    private func deleteItems(_ plan: RepoCleanPlan) async {
        // remove old pkginfo and referenced pkgs
        for item in plan.itemsToDelete {
            await delete(item.identifier)
            for pkg in plan.pkgsToDelete(with: item) {
                await delete("pkgs/" + pkg.path)
            }
        }
        for pkg in plan.orphanedPkgs {
            await delete("pkgs/" + pkg)
        }
    }

    private func delete(_ identifier: String) async {
        print("Removing \(identifier)")
        do {
            try await repo.delete(identifier)
        } catch {
            printStderr("Error deleting \(identifier): \(error.localizedDescription)")
        }
    }

    /// Rebuilds our catalogs
    private func makeCatalogs() async {
        do {
            var catalogsmaker = try await CatalogsMaker(repo: repo, options: MakeCatalogOptions())
            await catalogsmaker.makecatalogs()
            if !catalogsmaker.errors.isEmpty {
                print("\nThe following issues occurred while building catalogs:\n")
                for error in catalogsmaker.errors {
                    printStderr(error)
                }
            }
        } catch {
            printStderr("Error building catalogs: \(error.localizedDescription)")
        }
    }
}

/// Reads what we need from the repo's manifests and pkginfo files.
///
/// `@unchecked Sendable` because Repo isn't Sendable. See maxConcurrentReads.
private struct RepoReader: @unchecked Sendable {
    let repo: Repo

    func itemReferences(inManifestNamed name: String) async -> Result<[ItemReference], MunkiError> {
        do {
            let data = try await repo.get("manifests/\(name)")
            let manifest = try Manifest(readPlist(fromData: data) as? PlistDict ?? [:])
            return .success(ItemReference.all(inManifest: manifest))
        } catch {
            return .failure(unexpectedError(error, name))
        }
    }

    func pkginfo(named name: String, deploymentDate: Date) async -> Result<RepoPkginfo, MunkiError> {
        let identifier = "pkgsinfo/\(name)"
        do {
            let data = try await repo.get(identifier)
            let pkginfo = try PkgInfo(readPlist(fromData: data) as? PlistDict ?? [:])
            guard let item = RepoPkginfo(
                pkginfo, identifier: identifier, size: data.count, deploymentDate: deploymentDate
            ) else {
                return .failure(MunkiError("Missing 'name' or 'version' keys in \(name)"))
            }
            return .success(item)
        } catch {
            return .failure(unexpectedError(error, name))
        }
    }

    private func unexpectedError(_ error: Error, _ name: String) -> MunkiError {
        return MunkiError("Unexpected error for \(name): \(error.localizedDescription)")
    }
}

///  Returns sizes in human-readable units.
func humanReadable(_ sizeInBytes: Int) -> String {
    if sizeInBytes < 1024 {
        return "\(sizeInBytes) bytes"
    }
    var value = Double(sizeInBytes) / 1024
    var unit = "KB"
    for largerUnit in ["MB", "GB", "TB", "PB"] where value >= 1024 {
        value /= 1024
        unit = largerUnit
    }
    return "\((value * 10).rounded() / 10) \(unit)"
}
