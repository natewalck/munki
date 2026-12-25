//
//  osutils.swift
//  munki
//
//  Created by Greg Neagle on 7/2/24.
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
import IOKit
import SystemConfiguration

/// Returns the macOS version
func getOSVersion(onlyMajorMinor: Bool = true) -> String {
    let version = ProcessInfo().operatingSystemVersion

    if version.patchVersion == 0 || onlyMajorMinor {
        return "\(version.majorVersion).\(version.minorVersion)"
    } else {
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }
}

/// Returns the major OS version component as an integer; ie 10, 11, 26, 27...
func osMajorVersion() -> Int {
    return ProcessInfo().operatingSystemVersion.majorVersion
}

/// Returns console user (the current GUI user)
func getConsoleUser() -> String {
    return SCDynamicStoreCopyConsoleUser(nil, nil, nil) as? String ?? ""
}

/// The account that runs Setup Assistant on a new Mac. No one is logged in yet.
private let setupAssistantUser = "_mbsetupuser"

/// Gets a list of GUI users, including any switched away via fast user switching
func currentGUIUsers() -> [String] {
    // `who` still lists the old user after a forced logout, so it is only
    // the fallback
    if let sessions = consoleSessions() {
        return guiUsers(inConsoleSessions: sessions)
    }
    return guiUsersFromWho()
}

/// Returns macOS's own list of GUI sessions, or nil if it can't be read
private func consoleSessions() -> [PlistDict]? {
    // 0 is the default main port. Its constant's name depends on the macOS version.
    let root = IORegistryGetRootEntry(0)
    defer { IOObjectRelease(root) }
    let property = IORegistryEntryCreateCFProperty(
        root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0
    )
    return property?.takeRetainedValue() as? [PlistDict]
}

/// Returns the users of the given GUI sessions, leaving out Setup Assistant and
/// the login window, which has a session of its own that belongs to a system
/// account.
/// When in doubt, a session counts as a user, so that nothing is installed
/// as if no one were logged in.
func guiUsers(inConsoleSessions sessions: [PlistDict]) -> [String] {
    let loginWindowUIDs = [0, 88] // root, _windowserver
    return sessions.compactMap { session in
        let loginDone = session["kCGSessionLoginDoneKey"] as? Bool ?? true
        let uid = session["kCGSSessionUserIDKey"] as? Int ?? -1
        if !loginDone, loginWindowUIDs.contains(uid) {
            return nil
        }
        let user = session["kCGSSessionUserNameKey"] as? String ?? "unknown"
        return user == setupAssistantUser ? nil : user
    }
}

/// Gets a list of GUI users by parsing the output of /usr/bin/who
private func guiUsersFromWho() -> [String] {
    var guiUsers = [String]()
    let result = runCLI("/usr/bin/who")
    for line in result.output.components(separatedBy: .newlines) {
        let parts = line.components(separatedBy: .whitespaces).filter {
            !$0.isEmpty
        }
        if parts.count > 1, parts[1] == "console", parts[0] != setupAssistantUser {
            guiUsers.append(parts[0])
        }
    }
    return guiUsers
}

/// Returns the number of seconds since the last mouse or keyboard event.
func getIdleSeconds() -> Int {
    return Int(hidIdleTime() / 1_000_000_000)
}

/// Determine if the network is up by looking for any non-loopback
/// internet network interfaces.
///
/// Returns:
/// Boolean. true if non-loopback is found (network is up), false otherwise.
func networkUp() -> Bool {
    // TODO: replace this with something better that also handles IPv6
    let result = runCLI("/sbin/ifconfig", arguments: ["-a", "inet"])
    if result.exitcode == 0 {
        for line in result.output.components(separatedBy: .newlines) {
            if line.contains("inet") {
                let parts = line.components(separatedBy: .whitespaces)
                if parts.count > 2 {
                    let ip = parts[2]
                    if ip.components(separatedBy: ".").count == 4,
                       !["127.0.0.1", "0.0.0.0"].contains(ip)
                    {
                        // found an IPv4 address that's not a loopback address
                        return true
                    }
                }
            }
        }
    }
    return false
}

/// Trigger the detection of new network hardware, like a USB-to-Ethernet adapter
func detectNetworkHardware() {
    _ = runCLI("/usr/sbin/networksetup", arguments: ["-detectnewhardware"])
}
