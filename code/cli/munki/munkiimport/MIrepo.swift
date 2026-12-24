//
//  MIrepo.swift
//  munki
//
//  Created by Greg Neagle on 7/12/24.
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

import ArgumentParser
import Foundation

extension MunkiImport {
    /// Adds an icon to the repo, if the admin supplied one or wants us to extract one
    func importIcon(for pkginfo: PlistDict, to repo: Repo) async throws {
        if let iconPath = munkiImportOptions.iconPath,
           let name = pkginfo["name"] as? String
        {
            do {
                _ = try await convertAndInstallIcon(repo, name: name, iconPath: iconPath)
            } catch let error as MunkiError {
                printStderr("Error importing \(iconPath): \(error.description)")
            }
            if !munkiImportOptions.extractIcon {
                return
            }
        } else if !munkiImportOptions.extractIcon {
            if await iconIsInRepo(repo, pkginfo: pkginfo) {
                return
            }
            print("No existing product icon found.")
            if !userSaysYes(to: "Attempt to create a product icon? [y/N]") {
                return
            }
        }
        await extractIcon(for: pkginfo, to: repo)
    }

    private func extractIcon(for pkginfo: PlistDict, to repo: Repo) async {
        print("Attempting to extract and upload icon...")
        do {
            let importedPaths = try await extractAndCopyIcon(repo, installerItem: installerItem, pkginfo: pkginfo)
            if importedPaths.isEmpty {
                print("No icons found for import.")
            } else {
                print("Imported " + importedPaths.joined(separator: ", "))
            }
        } catch let error as MunkiError {
            printStderr("Error importing icons: \(error.description)")
        } catch {
            printStderr("Error importing icons: \(error)")
        }
    }

    /// Copies the installer item, and the uninstaller item if there is one, to the repo.
    /// Updates the pkginfo with their actual locations.
    func uploadInstallerItems(for pkginfo: inout PlistDict, to repo: Repo) async throws {
        pkginfo["installer_item_location"] = try await upload(installerItem, pkginfo: pkginfo, to: repo)
        if let uninstallerItem = packageOptions.uninstalleritem {
            pkginfo["uninstaller_item_location"] = try await upload(uninstallerItem, pkginfo: pkginfo, to: repo)
        }
    }

    /// Copies an item to the repo, and returns its path relative to the repo's pkgs
    private func upload(_ itemPath: String, pkginfo: PlistDict, to repo: Repo) async throws -> String {
        do {
            let itemName = (itemPath as NSString).lastPathComponent
            print("Copying \(itemName) to repo...")
            let uploadedPath = try await copyInstallerItemToRepo(
                repo,
                itempath: itemPath,
                version: pkginfo["version"] as? String ?? "UNKNOWN",
                subdirectory: munkiImportOptions.subdirectory ?? ""
            )
            print("Copied \(itemName) to \(uploadedPath).")
            return (uploadedPath as NSString).pathComponents.dropFirst().joined(separator: "/")
        } catch let error as MunkiError {
            printStderr("Error importing \(itemPath): \(error.description)")
            throw ExitCode(-1)
        } catch {
            printStderr("Error importing \(itemPath): \(error)")
            throw ExitCode(-1)
        }
    }

    /// Rebuilds catalogs if --rebuild-catalogs was specified, or if we're in interactive
    /// mode and the admin says to
    func rebuildCatalogsIfWanted(_ repo: Repo) async throws {
        if munkiImportOptions.rebuildCatalogs {
            print("Rebuilding catalogs...")
        } else if munkiImportOptions.nointeractive || !userSaysYes(to: "Rebuild catalogs? [y/N]") {
            return
        }
        var catalogsmaker = try await CatalogsMaker(repo: repo)
        await catalogsmaker.makecatalogs()
        for error in catalogsmaker.errors {
            printStderr(error)
        }
    }
}
