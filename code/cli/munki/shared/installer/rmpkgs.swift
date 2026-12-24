//
//  rmpkgs.swift
//  munki
//
//  Created by Greg Neagle on 7/17/24.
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

private let display = DisplayAndLog(logname: "removepackages.log")

/// Removes info about pkgid from Apple's pkgutil database
func forgetPkgFromAppleDB(_ pkgid: String) {
    let result = runCLI("/usr/sbin/pkgutil", arguments: ["--forget", pkgid])
    if result.exitcode == 0 {
        if !result.output.isEmpty {
            display.detail(result.output)
        }
    } else {
        display.warning("pkgutil --forget for \(pkgid) returned an error: \(result.error)")
    }
}

/// Removes receipt data from our internal package database,
/// and optionally Apple's package database.
/// Every package is also removed from Apple's database, even if we can't remove it from ours.
/// If anything can't be removed from our database, the other work is still done,
/// and an error listing the problems is thrown at the end.
/// - Parameter forget: removes a package from Apple's database; tests can replace this
func removePkgReceipts(
    pkgKeys: [String],
    updateApplePkgDB: Bool = true,
    forget: (String) -> Void = forgetPkgFromAppleDB
) throws {
    let taskCount = pkgKeys.count

    display.minorStatus("Removing receipt info")
    displayPercentDone(current: 0, maximum: taskCount)
    var taskIndex = 0
    var failures = [String]()
    let connection = try SQL3Connection(pkgDBPath())

    for pkgKey in pkgKeys {
        taskIndex += 1
        defer { displayPercentDone(current: taskIndex, maximum: taskCount) }
        guard let intPkgKey = Int(pkgKey) else {
            continue
        }
        let query = try SQL3Statement(
            connection: connection,
            SQLString: "SELECT pkgid FROM pkgs WHERE pkg_key = ?"
        )
        try query.bindInt64(intPkgKey, position: 1)
        let queryResult = query.step()
        if queryResult == SQL3Status.row {
            let pkgid = query.text(column: 0)
            display.detail("Removing package data from internal database...")
            do {
                try deletePkgKeyFromDB(connection: connection, pkgKey: intPkgKey)
            } catch {
                display.error("Could not remove receipt data for \(pkgid) from internal database: \(error)")
                failures.append(pkgid)
            }
            // The package is gone, so forget it even if we couldn't update our own database
            if updateApplePkgDB {
                forget(pkgid)
            }
        } else if queryResult != SQL3Status.done {
            display.error("Could not look up pkg_key \(pkgKey) in internal database: \(connection.errorMessage())")
            failures.append("pkg_key \(pkgKey)")
        }
    }
    // now remove orphaned paths from DB
    let statement = try SQL3Statement(
        connection: connection,
        SQLString: "DELETE FROM paths WHERE path_key NOT IN (SELECT DISTINCT path_key FROM pkgs_paths)"
    )
    if statement.step() != SQL3Status.done {
        display.error("Could not remove orphaned paths from internal database: \(connection.errorMessage())")
        failures.append("orphaned paths")
    }
    displayPercentDone(current: taskCount, maximum: taskCount)
    if !failures.isEmpty {
        throw MunkiError("Could not remove receipt data for: \(failures.joined(separator: ", "))")
    }
}

/// Deletes our internal package database and its log files.
/// shouldRebuildReceiptDB() is true when the database is missing, so the next call to
/// removePackages builds a new one.
func removeReceiptDB() {
    let filemanager = FileManager.default
    let dbPath = pkgDBPath()
    for suffix in ["", "-wal", "-shm", "-journal"] {
        let path = dbPath + suffix
        if filemanager.fileExists(atPath: path) {
            do {
                try filemanager.removeItem(atPath: path)
            } catch {
                display.warning("Could not remove \(path): \(error)")
            }
        }
    }
}

/// Removes receipt data for the packages from our internal package database, and optionally
/// from Apple's. If there are any problems with our database, we can't trust what is left in
/// it, so it is deleted and will be rebuilt the next time it's needed.
/// Returns true if all the receipt data was removed without problems.
@discardableResult
func removeReceiptData(
    pkgKeys: [String],
    updateApplePkgDB: Bool = true,
    forget: (String) -> Void = forgetPkgFromAppleDB
) -> Bool {
    do {
        try removePkgReceipts(pkgKeys: pkgKeys, updateApplePkgDB: updateApplePkgDB, forget: forget)
        return true
    } catch {
        display.error("Failed to remove pkg receipts: \(error)")
        display.warning("Discarding the internal package database; it will be rebuilt when it's next needed.")
        removeReceiptDB()
        return false
    }
}

/// Check the path to see if it's inside a bundle.
func pathIsInsideBundle(_ path: String) -> Bool {
    var currentPath = path
    while currentPath.count > 1 {
        if pathIsBundle(currentPath) {
            return true
        }
        // chop off last item in path
        currentPath = (currentPath as NSString).deletingLastPathComponent
    }
    // if we get here, we didn't find a bundle path
    return false
}

/// Attempts to remove one item from the filesystem, if it's there.
/// Returns a description of the problem if there is one.
private func removeFilesystemItem(_ item: String, forceDeleteBundles: Bool) -> String? {
    let filemanager = FileManager.default
    let pathToRemove = "/" + item

    func remove() -> String? {
        do {
            try filemanager.removeItem(atPath: pathToRemove)
            return nil
        } catch {
            return "Couldn't remove item \(pathToRemove): \(error)"
        }
    }

    // Check existence without following symlinks
    guard let filetype = fileType(pathToRemove) else {
        display.debug("\(pathToRemove) does not exist")
        return nil
    }
    if filetype == .typeRegular || filetype == .typeSymbolicLink {
        display.detail("Removing: \(pathToRemove)")
        return remove()
    }
    if filetype != .typeDirectory {
        // filetype we don't know how to handle
        return "Couldn't remove item \(item): unsupported filesystem type"
    }
    // it must be a directory
    let dirContents: [String]
    do {
        dirContents = try filemanager.contentsOfDirectory(atPath: pathToRemove)
    } catch {
        return "Couldn't get contents of directory \(item): \(error)"
    }
    if dirContents.isEmpty || dirContents == [".DS_Store"] {
        // directory is empty, so remove it
        // If there's only a .DS_Store file we'll consider it empty
        return remove()
    }
    if forceDeleteBundles {
        // the directory is marked for deletion but isn't empty.
        // if it's a bundle (like .app), we should remove it anyway -
        // no use having a broken bundle hanging around
        if pathIsBundle(pathToRemove) {
            return remove()
        }
        // if this path is inside a bundle, we don't need to warn
        // because it's going to be removed with the bundle.
        if pathIsInsideBundle(pathToRemove) {
            return nil
        }
    }
    return "Did not remove \(pathToRemove) because it is not empty."
}

/// Attempts to remove all the paths in the pathsToRemove list
func removeFilesystemItems(pathsToRemove: [String], forceDeleteBundles: Bool) {
    var removalErrors = [String]()
    let itemCount = pathsToRemove.count
    display.majorStatus("Removing \(itemCount) filesystem items")
    displayPercentDone(current: 0, maximum: itemCount)
    // in reverse order, so a directory's contents are removed before the directory
    for (index, item) in pathsToRemove.sorted().reversed().enumerated() {
        if (index + 1) % 100 == 0 {
            displayPercentDone(current: index + 1, maximum: itemCount)
        }
        if let problem = removeFilesystemItem(item, forceDeleteBundles: forceDeleteBundles) {
            display.error(problem)
            removalErrors.append(problem)
        }
    }
    if !removalErrors.isEmpty {
        display.info("---------------------------------------------------")
        display.info("There were problems removing some filesystem items.")
        display.info("---------------------------------------------------")
        display.info(removalErrors.joined(separator: "\n"))
    }
}

/// Our main function, called to remove items based on receipt info.
/// if listFiles is true, this is a dry run
func removePackages(
    _ pkgids: [String],
    forceDeleteBundles: Bool = false,
    listFiles: Bool = false,
    rebuildPkgDB: Bool = false,
    noRemoveReceipts: Bool = false,
    noUpdateApplePkgDB: Bool = false
) async -> Int {
    if pkgids.isEmpty {
        display.error("You must specify at least one package to remove!")
        return -2
    }

    let MAX_LOGFILE_SIZE = 1_000_000
    // rotate our removepackages log if it's getting too big
    display.rotate(ifLargerThan: MAX_LOGFILE_SIZE)

    do {
        try await initReceiptDB(forcerebuild: rebuildPkgDB)
    } catch _ as UserCancelled {
        return -128
    } catch {
        display.error("Could not initialize receipt database: \(error)")
        return -3
    }
    var pkgKeys = [String]()
    do {
        pkgKeys = try getPkgKeysFromPkgDB(pkgids: pkgids)
        if pkgKeys.isEmpty {
            throw MunkiError("No matching pkgs found in database for \(pkgids)")
        }
    } catch {
        display.error("Error retrieving pkg keys: \(error)")
        return -4
    }
    if stopRequested() {
        return -128
    }
    var pathsToRemove = [String]()
    do {
        display.minorStatus("Determining which filesystem items to remove")
        if display.munkistatusoutput {
            munkiStatusPercent(-1)
        }
        pathsToRemove = try getPathsToRemove(pkgKeys: pkgKeys)
    } catch {
        display.error("Error getting paths to remove: \(error)")
        return -4
    }
    if pathsToRemove.isEmpty {
        display.minorStatus("Nothing to remove.")
    } else if listFiles {
        // only print the paths to be removed; don't actually remove them
        print("The following filesystem items would be removed:")
        for path in pathsToRemove.sorted() {
            print("    /" + path)
        }
    } else {
        if display.munkistatusoutput {
            munkiStatusDisableStopButton()
        }
        removeFilesystemItems(
            pathsToRemove: pathsToRemove, forceDeleteBundles: forceDeleteBundles
        )
        if !noRemoveReceipts {
            removeReceiptData(pkgKeys: pkgKeys, updateApplePkgDB: !noUpdateApplePkgDB)
        }
        if display.munkistatusoutput {
            munkiStatusEnableStopButton()
        }
        display.minorStatus("Package removal finished.")
    }
    return 0
}
