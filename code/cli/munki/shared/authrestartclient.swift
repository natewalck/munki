//
//  authrestartclient.swift
//  munki
//
//  Created by Greg Neagle on 1/4/25.
//  Copyright 2025-2026 The Munki Project. All rights reserved.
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

private let AUTHRESTARTD_SOCKET = "/var/run/authrestartd"
private let DEBUG = false

/// Error to throw for errors in AuthRestartClient
nonisolated final class AuthRestartClientError: MunkiError, @unchecked Sendable {}

/// Handles communication with authrestartd daemon
class AuthRestartClient {
    var client: UNIXDomainSocketClient?
    /// How many seconds to wait for each reply
    private let replyTimeout: Int

    init(replyTimeout: Int = 10) {
        self.replyTimeout = replyTimeout
    }

    /// Connect to appusaged
    func connect() throws {
        client = try UNIXDomainSocketClient(debug: DEBUG)
        try client?.connect(to: AUTHRESTARTD_SOCKET)
    }

    /// Send a request to appusaged
    func sendRequest(_ request: PlistDict) throws -> String {
        guard let client else {
            throw AuthRestartClientError("No valid socket client")
        }
        guard let requestData = try? plistToData(request) else {
            throw AuthRestartClientError("Failed to serialize request")
        }
        try client.sendData(requestData)
        let reply = (try? client.readString(timeout: replyTimeout)) ?? ""
        if reply.isEmpty {
            return "ERROR:No reply"
        }
        return reply.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Disconnect from appusaged
    func disconnect() {
        client?.close()
    }

    /// Send a request and return the result
    func process(_ request: PlistDict) throws -> String {
        try connect()
        let result = try sendRequest(request)
        disconnect()
        return result
    }

    /// Returns a boolean to indicate if FileVault is active
    func fvIsActive() throws -> Bool {
        let result = try process(["task": "verify_filevault"])
        return result.hasPrefix("OK")
    }

    /// Returns true if username can unlock the FV volume
    func verifyUser(_ username: String) throws -> Bool {
        let request = ["task": "verify_user", "username": username]
        let result = try process(request)
        return result.hasPrefix("OK")
    }

    /// Returns true if plist containing a FV recovery key is present
    func verifyRecoveryKeyPresent() throws -> Bool {
        let request = ["task": "verify_recovery_key_present"]
        let result = try process(request)
        return result.hasPrefix("OK")
    }

    /// Returns True if we are ready to attempt an auth restart
    func verifyCanAttemptAuthRestart() throws -> Bool {
        let request = ["task": "verify_can_attempt_auth_restart"]
        let result = try process(request)
        return result.hasPrefix("OK")
    }

    /// Stores a FV password with authrestartd
    func storePassword(_ password: String, username: String = "") throws {
        var request = ["task": "store_password", "password": password]
        if !username.isEmpty {
            request["username"] = username
        }
        let result = try process(request)
        if !result.hasPrefix("OK") {
            throw AuthRestartClientError("Could not store password: \(result)")
        }
    }

    /// Tells authrestartd to perform a restart
    func restart() throws {
        let request = ["task": "restart"]
        let result = try process(request)
        if !result.hasPrefix("OK") {
            throw AuthRestartClientError("Could not restart: \(result)")
        }
    }

    /// Sets up a delayed auth restart
    func setupDelayedAuthRestart(delayMinutes: Int = -1) throws {
        let request = ["task": "delayed_authrestart", "delayminutes": delayMinutes] as PlistDict
        let result = try process(request)
        if !result.hasPrefix("OK") {
            throw AuthRestartClientError("Could not setup delayed auth restart: \(result)")
        }
    }
}
