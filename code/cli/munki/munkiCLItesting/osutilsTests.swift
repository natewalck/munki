//
//  osutilsTests.swift
//  munkiCLItesting
//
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

import Testing

/// Which console sessions count as a logged in user. The sessions are cut down
/// from what macOS 27 reported before and after a forced logout.
struct guiUsersTests {
    let signedIn: PlistDict = [
        "kCGSSessionUserNameKey": "vmuser",
        "kCGSSessionUserIDKey": 501,
        "kCGSessionLoginDoneKey": true,
        "kCGSSessionOnConsoleKey": true,
    ]
    let loginWindow: PlistDict = [
        "kCGSSessionUserNameKey": "unknown",
        "kCGSSessionUserIDKey": 88,
        "kCGSessionLoginDoneKey": false,
        "kCGSSessionOnConsoleKey": true,
    ]

    @Test func signedInUserCounts() {
        #expect(guiUsers(inConsoleSessions: [signedIn]) == ["vmuser"])
    }

    @Test func loginWindowIsNotAUser() {
        #expect(guiUsers(inConsoleSessions: [loginWindow]).isEmpty)
        #expect(guiUsers(inConsoleSessions: []).isEmpty)
    }

    @Test func switchedAwayUserCounts() {
        var switchedAway = signedIn
        switchedAway["kCGSSessionOnConsoleKey"] = false
        #expect(guiUsers(inConsoleSessions: [loginWindow, switchedAway]) == ["vmuser"])
    }

    @Test func userWhoIsStillLoggingInCounts() {
        var loggingIn = signedIn
        loggingIn["kCGSessionLoginDoneKey"] = false
        #expect(guiUsers(inConsoleSessions: [loggingIn]) == ["vmuser"])
    }

    @Test func signedInRootCounts() {
        let root: PlistDict = [
            "kCGSSessionUserNameKey": "root",
            "kCGSSessionUserIDKey": 0,
            "kCGSessionLoginDoneKey": true,
        ]
        #expect(guiUsers(inConsoleSessions: [root]) == ["root"])
    }

    @Test func setupAssistantIsNotAUser() {
        let setupAssistant: PlistDict = [
            "kCGSSessionUserNameKey": "_mbsetupuser",
            "kCGSSessionUserIDKey": 248,
            "kCGSessionLoginDoneKey": true,
        ]
        #expect(guiUsers(inConsoleSessions: [setupAssistant]).isEmpty)
        #expect(guiUsers(inConsoleSessions: [setupAssistant, signedIn]) == ["vmuser"])
    }

    @Test func sessionThatMacOSDoesNotDescribeCounts() {
        #expect(guiUsers(inConsoleSessions: [[:]]) == ["unknown"])
    }
}
