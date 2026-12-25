//
//  authrestart.swift
//  Managed Software Center
//
//  Created by Greg Neagle on 6/29/18.
//  Copyright © 2018-2026 The Munki Project. All rights reserved.
//

import Foundation

/// We ask authrestartd from the main thread, so don't wait long for it
private func authRestartClient() -> AuthRestartClient {
    return AuthRestartClient(replyTimeout: 1)
}

// Higher-level wrapper functions that swallow AuthRestartClientErrors

func fvIsActive() -> Bool {
    // Returns true if FileVault can be verified to be active,
    // false otherwise
    do {
        return try authRestartClient().fvIsActive()
    } catch {
        msc_debug_log("fvIsActive(): Caught \(error)")
        return false
    }
}

func verifyUser(_ username: String) -> Bool {
    // Returns true if user can be verified to be able to perform an
    // authrestart, false otherwise
    do {
        return try authRestartClient().verifyUser(username)
    } catch {
        msc_debug_log("verifyUser(): Caught \(error)")
        return false
    }
}

func verifyRecoveryKeyPresent() -> Bool {
    // Returns true if we have a plist with a FileVault recovery key,
    // false otherwise
    do {
        return try authRestartClient().verifyRecoveryKeyPresent()
    } catch {
        msc_debug_log("verifyRecoveryKeyPresent(): Caught \(error)")
        return false
    }
}

func verifyCanAttemptAuthRestart() -> Bool {
    // Returns true if we have what we need to attempt an auth restart
    do {
        return try authRestartClient().verifyCanAttemptAuthRestart()
    } catch {
        msc_debug_log("verifyCanAttemptAuthRestart(): Caught \(error)")
        return false
    }
}

func storePassword(_ password: String, forUserName username: String = "") -> Bool {
    // Stores a password for later authrestart usage.
    // Returns boolean to indicate success/failure
    do {
        try authRestartClient().storePassword(password, username: username)
        return true
    } catch {
        msc_debug_log("storePassword(): Caught \(error)")
        return false
    }
}
