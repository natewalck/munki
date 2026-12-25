//
//  dmg.swift
//  munki
//
//  Created by Greg Neagle on 8/4/24.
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

private let display = DisplayAndLog.main

/// Sets owner, group and mode for path from info in itemInfo.
/// Returns 0 on success, non-zero otherwise.
func setPermissions(_ itemInfo: ItemToCopy, path: String) -> Int {
    // Yes, we could call FileManager methods like setAttributes(_:ofItemAtPath:),
    // But the user and group might be names or numbers, and the mode is
    // supposed to be symbolic (but could also be in the format of "777",
    // So we're just going to call `chown` and `chmod`. This also allow us to easily
    // set these attributes recursively.

    let itemName = (path as NSString).lastPathComponent
    // set owner and group
    let owner = "\(itemInfo.user):\(itemInfo.group)"
    display.detail("Setting owner and group for '\(itemName)' to '\(owner)'")
    let chownResult = runCLI("/usr/sbin/chown", arguments: ["-R", owner, path])
    if chownResult.exitcode != 0 {
        display.error("Error setting owner and group for \(itemName): (\(chownResult.exitcode)) \(chownResult.error)")
        return chownResult.exitcode
    }

    // set mode
    display.detail("Setting mode for '\(itemName)' to '\(itemInfo.mode)'")
    let chmodResult = runCLI("/bin/chmod", arguments: ["-R", itemInfo.mode, path])
    if chmodResult.exitcode != 0 {
        display.error("Error setting mode for \(itemName): \(chmodResult.error)")
        return chownResult.exitcode
    }

    // success!
    return 0
}

/// Validates source and destination for item to be copied from a mounted disk image.
/// Returns the paths to copy from and to, or nil if there's a problem.
func validateSourceAndDestination(mountpoint: String, item: ItemToCopy) -> (source: String, destination: String)? {
    // Ensure source item is defined
    guard let sourceItemName = item.sourceItem else {
        display.error("Missing name of item to copy!")
        return nil
    }
    // Ensure source item exists
    let sourceItemPath = (mountpoint as NSString).appendingPathComponent(sourceItemName)
    if !pathExists(sourceItemPath) {
        display.error("Source item \(sourceItemName) does not exist!")
        return nil
    }
    // get destination path and name
    var destinationPath = item.destinationPath ?? ""
    var destinationItemName = item.destinationItem ?? ""
    if destinationPath.isEmpty {
        destinationPath = destinationItemName
        if !destinationPath.isEmpty {
            destinationItemName = (destinationPath as NSString).lastPathComponent
            destinationPath = (destinationPath as NSString).deletingLastPathComponent
        }
    }
    if destinationPath.isEmpty {
        // fatal!
        display.error("Missing destination path for item!")
        return nil
    }
    // create any needed intermediate directories for the destpath or fail
    if !createMissingDirs(destinationPath) {
        return nil
    }
    // setup full destination path using 'destination_item', if supplied,
    // source_item if not.
    let itemName = pathBaseName(destinationItemName.isEmpty ? sourceItemName : destinationItemName)
    return (sourceItemPath, (destinationPath as NSString).appendingPathComponent(itemName))
}

/// Subclass of ProcessRunner that handles the progress output from /usr/bin/ditto
class DittoRunner: ProcessRunner {
    var remainingErrorOutput = ""
    var totalBytesCopied = 0
    var sourceItemSize = 1

    init(sourcePath: String, destinationPath: String) {
        let tool = "/usr/bin/ditto"
        let arguments = ["-V", "--noqtn", sourcePath, destinationPath]
        sourceItemSize = getSize(sourcePath)
        super.init(tool, arguments: arguments)
    }

    /// ditto -V progress output goes to stderr(!)
    override func processError(_ str: String) {
        super.processError(str)
        let (lines, remainder) = linesAndRemainderOf(remainingErrorOutput + str)
        remainingErrorOutput = remainder
        for line in lines {
            let words = line.components(separatedBy: .whitespaces)
            if words.count > 1, words[1] == "bytes" {
                let bytesCopied = Int(words[0]) ?? 0
                totalBytesCopied += bytesCopied
                displayPercentDone(current: totalBytesCopied, maximum: sourceItemSize)
            }
        }
    }
}

/// Uses ditto to copy an item and provides progress output
func dittoWithProgress(sourcePath: String, destinationPath: String) async -> Int {
    let proc = DittoRunner(sourcePath: sourcePath, destinationPath: destinationPath)
    await proc.run()
    return proc.results.exitcode
}

/// Moves an item into place, replacing anything that's already there.
/// Returns true if successful.
private func moveIntoPlace(from tempPath: String, to destinationPath: String) -> Bool {
    let filemanager = FileManager.default
    if pathExists(destinationPath) {
        do {
            try filemanager.removeItem(atPath: destinationPath)
        } catch {
            display.error("Error removing existing item at destination: \(error.localizedDescription)")
            return false
        }
    }
    do {
        try filemanager.moveItem(atPath: tempPath, toPath: destinationPath)
    } catch {
        display.error("Error moving item to destination: \(error.localizedDescription)")
        return false
    }
    return true
}

/// Copies one item from the mountpoint to the startup disk, by way of a temporary directory
/// Returns 0 if no issues; some error code otherwise.
private func copyItem(_ item: ItemToCopy, fromMountpoint mountpoint: String, tempDir: String) async -> Int {
    guard let paths = validateSourceAndDestination(mountpoint: mountpoint, item: item) else {
        return -1
    }
    // validation passed, OK to copy
    display.minorStatus("Copying \((paths.source as NSString).lastPathComponent) to \(paths.destination)")
    let tempPath = (tempDir as NSString).appendingPathComponent((paths.destination as NSString).lastPathComponent)
    // copy the file or directory, removing the quarantine xattr and
    // preserving HFS+ compression
    let dittoresult = await dittoWithProgress(sourcePath: paths.source, destinationPath: tempPath)
    if dittoresult != 0 {
        display.error("Error copying \(paths.source) to \(tempPath)")
        return dittoresult
    }
    // remove com.apple.quarantine xattr since `man ditto` lies and doesn't
    // seem to actually always remove it
    removeQuarantineXattrsRecursively(tempPath)
    // set desired permissions for item
    let permsresult = setPermissions(item, path: tempPath)
    if permsresult != 0 {
        // setPermissions already displayed an error
        return permsresult
    }
    return moveIntoPlace(from: tempPath, to: paths.destination) ? 0 : -1
}

/// Copies items from the mountpoint to the startup disk
/// Returns 0 if no issues; some error code otherwise.
func copyItemsFromMountpoint(_ mountpoint: String, itemList: [ItemToCopy]) async -> Int {
    guard let tempDir = TempDir.shared.makeTempDir() else {
        display.error("Could not create a temporary directory!")
        return -1
    }
    for item in itemList {
        let result = await copyItem(item, fromMountpoint: mountpoint, tempDir: tempDir)
        if result != 0 {
            return result
        }
    }
    // all items were copied successfully, so we're done with this
    try? FileManager.default.removeItem(atPath: tempDir)
    return 0
}

/// Copies items from disk image to local disk
func copyFromDmg(dmgPath: String, itemList: [ItemToCopy]) async -> Int {
    if itemList.isEmpty {
        display.error("No items to copy!")
        return -1
    }
    display.minorStatus("Mounting disk image \((dmgPath as NSString).lastPathComponent)")
    if let mountpoint = try? mountdmg(dmgPath, skipVerification: true) {
        let retcode = await copyItemsFromMountpoint(mountpoint, itemList: itemList)
        if retcode == 0 {
            display.minorStatus("The software was successfully installed.")
        }
        do {
            try unmountdmg(mountpoint)
        } catch {
            display.error(error.localizedDescription)
        }
        return retcode
    } else {
        display.error("Could not mount disk image file \((dmgPath as NSString).lastPathComponent)")
        return -1
    }
}

/// Creates any missing intermediate directories so we can copy item.
/// Returns boolean to indicate success or failure
func createMissingDirs(_ path: String) -> Bool {
    let filemanager = FileManager.default
    if filemanager.fileExists(atPath: path) {
        // An existing non-directory cannot contain the requested path.
        return pathIsDirectory(path, followSymlinks: true)
    }
    var parentPath = path
    // find a parent path that actually exists
    while !filemanager.fileExists(atPath: parentPath) {
        if parentPath.isEmpty {
            // a relative path, such as "Applications/Tools", and its first directory doesn't exist
            display.error("Error creating path \(path): it is not a full path, and no parent directory exists")
            return false
        }
        parentPath = (parentPath as NSString).deletingLastPathComponent
    }
    // get the owner, group and mode of this directory
    do {
        let attrs = try filemanager.attributesOfItem(atPath: parentPath)
        let user = (attrs as NSDictionary).fileOwnerAccountID() ?? NSNumber(0)
        let group = (attrs as NSDictionary).fileGroupOwnerAccountID() ?? NSNumber(0)
        var mode = (attrs as NSDictionary).filePosixPermissions()
        if mode == 0 {
            mode = 0o755
        }
        let preservedAttrs = [
            FileAttributeKey.ownerAccountID: user,
            FileAttributeKey.groupOwnerAccountID: group,
            FileAttributeKey.posixPermissions: mode,
        ] as [FileAttributeKey: Any]
        try filemanager.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: preservedAttrs)
        return true
    } catch {
        display.error("Error creating path \(path): \(error.localizedDescription)")
        return false
    }
}
