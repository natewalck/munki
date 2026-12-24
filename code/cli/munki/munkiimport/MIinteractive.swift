//
//  MIinteractive.swift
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

import Foundation

/// Asks a yes or no question. Returns nil if there is no more input to read, which some
/// questions treat differently than "no".
private func ask(_ question: String) -> Bool? {
    print("\(question) ", terminator: "")
    return readLine().map { $0.lowercased().hasPrefix("y") }
}

/// Asks a yes or no question, treating the end of input as "no"
func userSaysYes(to question: String) -> Bool {
    return ask(question) ?? false
}

/// Asks a yes or no question, treating the end of input as "yes"
private func userSaysNo(to question: String) -> Bool {
    return ask(question) == false
}

/// Keys we copy from an existing item that the admin chooses to use as a template
private let templateKeys = [
    "name",
    "blocking_applications",
    "unattended_install",
    "unattended_uninstall",
    "requires",
    "update_for",
    "category",
    "developer",
    "icon_name",
    "unused_software_removal_info",
    "localized_strings",
    "featured",
]

private let templateBoolKeys = ["unattended_install", "unattended_uninstall", "featured"]

extension MunkiImport {
    /// Lets the admin edit the pkginfo and choose where in the repo to put the item.
    /// Returns false if they decide not to import it.
    mutating func editInteractively(_ pkginfo: inout PlistDict, repo: Repo) async -> Bool {
        // try to find existing pkginfo items that match this one
        if let matchingPkginfo = await findMatchingPkginfo(repo, pkginfo),
           !offerTemplate(matchingPkginfo, for: &pkginfo)
        {
            return false
        }
        promptForBasicEdits(&pkginfo)
        // warn if no 'is installed' criteria
        warnIfNoValidInstallsCriteria(pkginfo)
        if userSaysNo(to: "\nImport this item? [y/N]") {
            return false
        }
        if munkiImportOptions.subdirectory == nil {
            munkiImportOptions.subdirectory = existingSubdirectory(in: repo)
        }
        munkiImportOptions.subdirectory = await promptForSubdirectory(repo, munkiImportOptions.subdirectory)
        return true
    }

    /// Describes a similar item that's already in the repo, and offers to copy some of its
    /// info. Returns false if the admin decides not to import the new item.
    private mutating func offerTemplate(_ matchingPkginfo: PlistDict, for pkginfo: inout PlistDict) -> Bool {
        let matchingHash = matchingPkginfo["installer_item_hash"] as? String
        let isIdentical = matchingHash != nil && matchingHash == pkginfo["installer_item_hash"] as? String
        if isIdentical {
            print("***This item is identical to an existing item in the repo***:")
        } else {
            print("This item is similar to an existing item in the repo:")
        }
        for (label, key) in [
            ("Item name", "name"),
            ("Display name", "display_name"),
            ("Description", "description"),
            ("Version", "version"),
            ("Installer item path", "installer_item_location"),
        ] {
            if let value = matchingPkginfo[key] as? String {
                print("\(leftPad(label, 21)): \(value)")
            }
        }
        print()
        if isIdentical, userSaysNo(to: "Import this item anyway? y/N]") {
            return false
        }
        if userSaysYes(to: "Use existing item as a template? [y/N]") {
            copyTemplate(matchingPkginfo, to: &pkginfo)
        }
        return true
    }

    private mutating func copyTemplate(_ matchingPkginfo: PlistDict, to pkginfo: inout PlistDict) {
        if let displayName = matchingPkginfo["display_name"] as? String {
            pkginfo["display_name"] = displayName
        } else if pkginfo["display_name"] == nil {
            pkginfo["display_name"] = matchingPkginfo["name"]
        }
        if pkginfo["description"] == nil {
            pkginfo["description"] = matchingPkginfo["description"]
        }
        // if a subdirectory hasn't been specified, use the same one as the
        // matching pkginfo
        if munkiImportOptions.subdirectory == nil,
           let location = matchingPkginfo["installer_item_location"] as? String
        {
            munkiImportOptions.subdirectory = (location as NSString).deletingLastPathComponent
        }
        for key in templateKeys {
            guard let value = matchingPkginfo[key] else { continue }
            if templateBoolKeys.contains(key) {
                print("Copying \(key): \(String(value as? Bool ?? false).capitalized)")
            } else {
                print("Copying \(key): \(value)")
            }
            pkginfo[key] = value
        }
    }

    private func promptForBasicEdits(_ pkginfo: inout PlistDict) {
        func prompt(_ label: String, _ defaultText: String) -> String? {
            return getInput(prompt: leftPad(label, 20) + ": ", defaultText: defaultText)
        }

        for (label, key) in [
            ("Item name", "name"),
            ("Display name", "display_name"),
            ("Description", "description"),
            ("Version", "version"),
            ("Category", "category"),
            ("Developer", "developer"),
        ] {
            if let newValue = prompt(label, pkginfo[key] as? String ?? "") {
                pkginfo[key] = newValue
            }
        }
        for (label, key) in [
            ("Unattended install", "unattended_install"),
            ("Unattended uninstall", "unattended_uninstall"),
        ] {
            let currentValue = pkginfo[key] as? Bool ?? false
            if let newValue = prompt(label, String(currentValue).capitalized) {
                pkginfo[key] = newValue.lowercased().hasPrefix("t")
            }
        }
        let catalogs = pkginfo["catalogs"] as? [String] ?? ["testing"]
        if let newValue = prompt("Catalogs", catalogs.joined(separator: ",")) {
            pkginfo["catalogs"] = newValue.components(separatedBy: ",").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
        }
    }

    /// If we're using a file repo, the item being "imported" may actually already be in the
    /// repo, and we're just creating a pkginfo item for it. Returns the subdirectory the
    /// item is in, so we can use the same one for the pkginfo. Otherwise returns nil.
    /// We aren't handling the case of alternate implementations of FileRepo-like repos.
    private func existingSubdirectory(in repo: Repo) -> String? {
        guard let filerepo = repo as? FileRepo else { return nil }
        let repoPkgsDir = (filerepo.root as NSString).appendingPathComponent("pkgs") + "/"
        let installerItemPath = getAbsolutePath(installerItem)
        guard installerItemPath.hasPrefix(repoPkgsDir) else { return nil }
        let installerItemDir = (installerItemPath as NSString).deletingLastPathComponent
        return String(installerItemDir.dropFirst(repoPkgsDir.count))
    }
}
