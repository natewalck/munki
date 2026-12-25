//
//  osinstallerinfoTests.swift
//  munkiCLItesting
//
//  Created by Greg Neagle on 7/15/24.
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
import Testing

struct stagedOSInstallerTests {
    private func item(_ keys: PlistDict = [:]) -> PkgInfo {
        let copied = ["source_item": "Install macOS.app", "destination_path": "/Applications"]
        return PkgInfo(["name": "macOS", "version": "27.0", "items_to_copy": [copied]].merging(keys) { _, new in new })
    }

    /// The keys that Managed Software Center reads must all be there
    @Test func hasDefaultsForMissingKeys() throws {
        let staged = try #require(StagedOSInstaller(item: item()))
        #expect(staged.path == "/Applications/Install macOS.app")
        #expect(staged.visibleName == "macOS")
        #expect(staged.versionToInstall == "27.0")
        #expect(staged["description"] as? String == "")
        #expect(staged["developer"] as? String == "Apple")
        #expect(staged["installed"] as? Bool == false)
        #expect(staged["installed_size"] as? Int == 0)
        #expect(!staged.plist.keys.contains("category"))
    }

    @Test func prefersTheStagedKeys() throws {
        let staged = try #require(StagedOSInstaller(item: item([
            "display_name": "macOS Installer", "display_name_staged": "Install macOS",
            "description": "Downloads", "description_staged": "Installs",
            "installed_size": 1, "installed_size_staged": 2,
            "category": "OS",
        ])))
        #expect(staged.visibleName == "Install macOS")
        #expect(staged["description"] as? String == "Installs")
        #expect(staged["installed_size"] as? Int == 2)
        #expect(staged["category"] as? String == "OS")
    }

    @Test func usesTheDestinationItem() {
        let renamed = ["source_item": "a.app", "destination_path": "/Applications", "destination_item": "b.app"]
        #expect(getOSInstallerPath(item(["items_to_copy": [renamed]])) == "/Applications/b.app")
        let fullPath = ["source_item": "a.app", "destination_item": "/Applications/c.app"]
        #expect(getOSInstallerPath(item(["items_to_copy": [fullPath]])) == "/Applications/c.app")
    }

    @Test func needsAnItemToCopy() {
        #expect(StagedOSInstaller(item: item(["items_to_copy": [PlistDict]()])) == nil)
        #expect(StagedOSInstaller(item: PkgInfo(["name": "macOS"])) == nil)
    }
}
