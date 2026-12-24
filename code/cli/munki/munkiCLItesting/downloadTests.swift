//
//  downloadTests.swift
//  munkiCLItesting
//
//  Created by Greg Neagle on 1/18/26.
//

import Testing

struct downloadTests {
    @Test func getDownloadCachePathTests() {
        #expect(
            getDownloadCachePath("http://munki.local/repo/pkgs/bar.pkg") == managedInstallsDir(subpath: "Cache/bar.pkg")
        )
    }

    /// Only items that a download would help are precached
    @Test func itemsToPrecacheTests() {
        let installInfo: PlistDict = ["optional_installs": [
            ["name": "NotInstalled", "precache": true, "installed": false],
            ["name": "NoInstalledKey", "precache": true],
            ["name": "NeedsUpdate", "precache": true, "installed": true, "needs_update": true],
            ["name": "Current", "precache": true, "installed": true, "needs_update": false],
            ["name": "NoPrecache", "installed": false],
        ] as [PlistDict]]
        #expect(
            itemsToPrecache(installInfo).map { $0["name"] as? String } ==
                ["NotInstalled", "NoInstalledKey", "NeedsUpdate"]
        )
        #expect(itemsToPrecache([:]).isEmpty)
    }
}
