//
//  authrestartfunctions.swift
//  munki
//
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

// MARK: Higher-level wrapper functions that swallow AuthRestartClientErrors

/// Returns true if FileVault can be verified to be active, false otherwise
func fvIsActive() -> Bool {
    do {
        return try AuthRestartClient().fvIsActive()
    } catch {
        return false
    }
}

/// Returns true if user can be verified to be able to perform an authrestart, false otherwise
func verifyAuthRestartUser(_ username: String) -> Bool {
    do {
        return try AuthRestartClient().verifyUser(username)
    } catch {
        return false
    }
}

/// Returns true if we have a plist with a FileVault recovery key, false otherwise
func verifyRecoveryKeyPresent() -> Bool {
    do {
        return try AuthRestartClient().verifyRecoveryKeyPresent()
    } catch {
        return false
    }
}

/// Returns True if we have what we need to attempt an auth restart
func verifyCanAttemptAuthRestart() -> Bool {
    do {
        return try AuthRestartClient().verifyCanAttemptAuthRestart()
    } catch {
        return false
    }
}

/// Stores a password for later authrestart usage.
/// Returns boolean to indicate success/failure
func storePassword(_ password: String, username: String = "") -> Bool {
    do {
        try AuthRestartClient().storePassword(password, username: username)
        return true
    } catch {
        return false
    }
}

/// Performs a restart -- authenticated if possible.
/// Returns boolean to indicate success/failure
func performAuthRestart() -> Bool {
    do {
        try AuthRestartClient().restart()
        return true
    } catch {
        return false
    }
}

/// Sets up a delayed authrestart.
/// Returns boolean to indicate success/failure
func setupDelayedAuthRestart() -> Bool {
    do {
        try AuthRestartClient().setupDelayedAuthRestart()
        return true
    } catch {
        return false
    }
}
