//
//  SystemInfo.swift
//
//  Copyright © 2018-2026 The Munki Project. All rights reserved.
//

import Foundation
import SystemConfiguration

/// Returns true on Apple silicon, also for an app that runs under Rosetta
func isAppleSilicon() -> Bool {
    var system = utsname()
    uname(&system)
    let version = withUnsafeBytes(of: &system.version) { bytes in
        String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
    return version.contains("ARM64")
}

/// Returns the current GUI user
func getconsoleuser() -> String? {
    return SCDynamicStoreCopyConsoleUser(nil, nil, nil) as String?
}

/// Returns Munki's LogFile preference. Since this uses CFPreferencesCopyAppValue,
/// preferences can be defined several places. Precedence is:
/// - MCX/configuration profile
/// - ~/Library/Preferences/ManagedInstalls.plist
/// - /Library/Preferences/ManagedInstalls.plist
/// - the default here
func logFilePref() -> String {
    return CFPreferencesCopyAppValue("LogFile" as CFString, BUNDLE_ID) as? String
        ?? "\(DEFAULT_MANAGED_INSTALLS_DIR)/Logs/ManagedSoftwareUpdate.log"
}
