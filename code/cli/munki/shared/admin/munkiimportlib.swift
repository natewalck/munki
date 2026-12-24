//
//  munkiimportlib.swift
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

import Darwin.C
import Foundation

/// If there is exactly one supported architecture, return a string with it
/// Otherwise return empty string
func getSingleArch(_ pkginfo: PlistDict) -> String {
    if let archList = pkginfo["supported_architectures"] as? [String],
       archList.count == 1
    {
        return archList[0]
    }
    return ""
}

/// Copies an item to the appropriate place in the repo.
/// If itempath is a path within the repo/pkgs directory, copies nothing.
/// Renames the item if an item already exists with that name.
/// Returns the identifier for the item in the repo.
func copyInstallerItemToRepo(_ repo: Repo, itempath: String, version: String, subdirectory: String = "") async throws -> String {
    let destPath = ("pkgs" as NSString).appendingPathComponent(subdirectory)
    var itemName = (itempath as NSString).lastPathComponent
    var destIdentifier = (destPath as NSString).appendingPathComponent(itemName)

    // don't copy if the file is already in the repo
    if let filerepo = repo as? FileRepo {
        // FileRepo and subclasses have a fullPath method
        let repoPath = (filerepo.fullPath(destIdentifier) as NSString).standardizingPath
        let localPath = getAbsolutePath(itempath)
        if repoPath == localPath {
            // same file, no need to copy
            return destIdentifier
        }
    }
    let name = (itemName as NSString).deletingPathExtension
    var ext = (itemName as NSString).pathExtension
    if !ext.isEmpty {
        ext = "." + ext
    }
    if !version.isEmpty, !name.hasSuffix(version) {
        // add the version number to the end of the filename
        itemName = "\(name)-\(version)\(ext)"
        destIdentifier = (destPath as NSString).appendingPathComponent(itemName)
    }
    do {
        let pkgsList = try await listItemsOfKind(repo, "pkgs")
        var index = 0
        while pkgsList.contains(destIdentifier) {
            // try appending numbers until we have a unique name
            index += 1
            itemName = "\(name)__\(index)\(ext)"
            destIdentifier = (destPath as NSString).appendingPathComponent(itemName)
        }
    } catch let error as MunkiError {
        throw MunkiError("Unable to get list of current pkgs: \(error.description)")
    } catch {
        throw MunkiError("Unexpected error: \(error)")
    }
    do {
        try await repo.put(destIdentifier, fromFile: itempath)
        return destIdentifier
    } catch let error as MunkiError {
        throw MunkiError("Unable to copy \(itempath) to \(destIdentifier): \(error.description)")
    } catch {
        throw MunkiError("Unexpected error when copying \(itempath) to \(destIdentifier): \(error)")
    }
}

/// Saves pkginfo to <munki_repo>/pkgsinfo/subdirectory
/// Can throw PlistError.writeError, RepoError, or RepoCopyError
func copyPkgInfoToRepo(_ repo: Repo, pkginfo: PlistDict, subdirectory: String = "") async throws -> String {
    let pkginfoData = try plistToData(pkginfo)
    let destinationPath = ("pkgsinfo" as NSString).appendingPathComponent(subdirectory)
    var pkginfoExt = adminPref("pkginfo_extension") as? String ?? ""
    if !pkginfoExt.isEmpty, !pkginfoExt.hasPrefix(".") {
        pkginfoExt = "." + pkginfoExt
    }
    var arch = getSingleArch(pkginfo)
    if !arch.isEmpty {
        arch = "-" + arch
    }
    guard let name = pkginfo["name"] as? String else {
        throw MunkiError("pkginfo is missing value for 'name'")
    }
    guard let version = pkginfo["version"] as? String else {
        throw MunkiError("pkginfo is missing value for 'version'")
    }
    var pkginfoName = "\(name)-\(version)\(arch)\(pkginfoExt)"
    var pkginfoIdentifier = (destinationPath as NSString).appendingPathComponent(pkginfoName)
    do {
        let pkgsinfoList = try await listItemsOfKind(repo, "pkgsinfo")
        var index = 0
        while pkgsinfoList.contains(pkginfoIdentifier) {
            // try appending numbers until we have a unique name
            index += 1
            pkginfoName = "\(name)-\(version)\(arch)__\(index)\(pkginfoExt)"
            pkginfoIdentifier = (destinationPath as NSString).appendingPathComponent(pkginfoName)
        }
    } catch let error as MunkiError {
        throw MunkiError("Unable to get list of current pkgsinfo: \(error.description)")
    } catch {
        throw MunkiError("Unexpected error: \(error)")
    }
    do {
        try await repo.put(pkginfoIdentifier, content: pkginfoData)
        return pkginfoIdentifier
    }
}

/// Prompts the user for a subdirectory for the pkg and pkginfo
func promptForSubdirectory(_ repo: Repo, _ subdirectory: String?) async -> String {
    var existingSubdirs: Set<String> = []
    let pkgsinfoList = await (try? repo.list("pkgsinfo")) ?? [String]()
    for item in pkgsinfoList {
        existingSubdirs.insert((item as NSString).deletingLastPathComponent)
    }

    while true {
        if let selectedDir = getInput(prompt: "Upload item to subdirectory: ", defaultText: subdirectory) {
            if existingSubdirs.contains(selectedDir) {
                return selectedDir
            } else {
                print("pkgsinfo/\(selectedDir) does not exist or is empty. Use this directory? [y/N] ", terminator: "")
                if let answer = readLine(),
                   answer.lowercased().hasPrefix("y")
                {
                    return selectedDir
                }
            }
        }
    }
}

/// Opens pkginfo list in the user's chosen editor.
func editPkgInfoInExternalEditor(_ pkginfo: PlistDict) -> PlistDict {
    guard let editor = adminPref("editor") as? String, !editor.isEmpty else {
        return pkginfo
    }
    print("Edit pkginfo before upload? [y/N]: ", terminator: "")
    if let answer = readLine(),
       answer.lowercased().hasPrefix("y")
    {
        guard let tempDir = TempDir.shared.makeTempDir() else {
            printStderr("Could not get a temporary working directory")
            return pkginfo
        }
        defer {
            try? FileManager.default.removeItem(atPath: tempDir)
        }
        let name = pkginfo["name"] as? String ?? "pkginfo"
        let version = pkginfo["version"] as? String ?? ""
        let ext = adminPref("pkginfo_extension") as? String ?? ""
        let filename = "\(name)-\(version)\(ext)"
        let filePath = (tempDir as NSString).appendingPathComponent(filename)
        do {
            try writePlist(pkginfo, toFile: filePath)
        } catch let PlistError.writeError(description) {
            printStderr("Could not write pkginfo to temp file: \(filePath): \(description)")
            return pkginfo
        } catch {
            printStderr("Could not write pkginfo to temp file: \(error)")
            return pkginfo
        }
        var cmd = ""
        var args = [String]()
        if editor.hasSuffix(".app") {
            cmd = "/usr/bin/open"
            args = ["-a", editor, filePath]
            let result = runCLI(cmd, arguments: args)
            if result.exitcode != 0 {
                printStderr("Problem running editor \(editor): \(result.error)")
                return pkginfo
            }
            // wait for editor to exit
            var response: String? = "no"
            while let answer = response,
                  !answer.lowercased().hasPrefix("y")
            {
                print("Pkginfo editing complete? [y/N]: ", terminator: "")
                response = readLine()
            }
        } else {
            do {
                try posixSpawn(editor, filePath)
            } catch {
                printStderr(error.localizedDescription)
                return pkginfo
            }
        }
        // read edited pkginfo
        do {
            if let editedPkginfo = try readPlist(fromFile: filePath) as? PlistDict {
                return editedPkginfo
            } else {
                throw PlistError.readError(description: "Plist has bad format")
            }
        } catch let PlistError.readError(description) {
            printStderr("Problem reading edited pkginfo: \(description)")
            return pkginfo
        } catch {
            printStderr("Problem reading edited pkginfo: \(error)")
            return pkginfo
        }
    }
    return pkginfo
}
