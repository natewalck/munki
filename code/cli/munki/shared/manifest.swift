//
//  manifest.swift
//  munki
//
//  Copyright 2026 The Munki Project. All rights reserved.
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

/// A manifest, or an item in a manifest's `conditional_items`, which has the same keys and a
/// condition
struct Manifest: PlistRecord {
    var plist: PlistDict

    init(_ plist: PlistDict) {
        self.plist = plist
    }

    var catalogs: [String]? { strings("catalogs") }
    var includedManifests: [String]? { strings("included_manifests") }
    var conditionalItems: [Manifest]? { records("conditional_items") }
    /// only in conditional items
    var condition: String? { string("condition") }

    var managedInstalls: [String]? {
        get { strings("managed_installs") }
        set { plist["managed_installs"] = newValue }
    }

    var managedUninstalls: [String]? {
        get { strings("managed_uninstalls") }
        set { plist["managed_uninstalls"] = newValue }
    }

    var optionalInstalls: [String]? { strings("optional_installs") }

    var defaultInstalls: [String]? {
        get { strings("default_installs") }
        set { plist["default_installs"] = newValue }
    }
}
