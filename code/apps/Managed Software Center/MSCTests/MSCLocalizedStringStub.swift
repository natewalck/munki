//
//  MSCLocalizedStringStub.swift
//  MSCTests
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

/// Stands in for the app's MSCLocalizedString, which reads the app bundle and
/// custom.zip. Returning the key lets tests check which string was asked for,
/// whatever language the tests run in.
func MSCLocalizedString(_ key: String, comment _: String) -> String {
    return key
}
