//
//  pkginfoTests.swift
//  munkiCLItesting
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
import Testing

/// Pkginfo files are written by hand and by many tools, so these pin what happens with
/// unusual values
struct pkginfoTests {
    /// Reads a pkginfo from XML, since values from a file have other types than Swift literals
    private func parse(_ xml: String) throws -> PkgInfo {
        let plist = try readPlist(fromString: """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>\(xml)</dict></plist>
        """)
        return try PkgInfo(#require(plist as? PlistDict))
    }

    @Test func readsValuesFromAFile() throws {
        let pkginfo = try parse("""
        <key>name</key><string>Firefox</string>
        <key>version</key><string>131.0</string>
        <key>installer_item_size</key><integer>2048</integer>
        <key>autoremove</key><true/>
        <key>force_install_after_date</key><date>2026-01-05T09:00:00Z</date>
        <key>requires</key><array><string>A</string><string>B</string></array>
        <key>receipts</key><array><dict>
            <key>packageid</key><string>org.mozilla.firefox</string>
            <key>version</key><string>131.0</string>
            <key>optional</key><true/>
        </dict></array>
        """)
        #expect(pkginfo.name == "Firefox")
        #expect(pkginfo.version == "131.0")
        #expect(pkginfo.installerItemSize == 2048)
        #expect(pkginfo.autoremove)
        #expect(pkginfo.forceInstallAfterDate == Date(timeIntervalSince1970: 1_767_603_600))
        #expect(pkginfo.requires == ["A", "B"])
        let receipt = try #require(pkginfo.receipts?.first)
        #expect(receipt.packageid == "org.mozilla.firefox")
        #expect(receipt.version == "131.0")
        #expect(receipt.optional)
    }

    @Test func missingKeysHaveDefaults() {
        let pkginfo: PkgInfo = [:]
        #expect(pkginfo.name == nil)
        #expect(pkginfo.nameOrUnknown == "<unknown>")
        #expect(pkginfo.versionOrUnknown == "<unknown>")
        #expect(pkginfo.requiredItemNames == [])
        #expect(pkginfo.updateFor == [])
        #expect(pkginfo.installs == nil)
        #expect(pkginfo.receipts == nil)
        #expect(pkginfo.installerItemSize == nil)
        #expect(!pkginfo.autoremove)
        #expect(!pkginfo.onDemand)
        #expect(!pkginfo.uninstallable)
        #expect(pkginfo.uninstallMethod == "")
        #expect(pkginfo.restartAction == "None")
    }

    /// A version in a pkginfo should be a string. One that's a number doesn't count.
    @Test func valuesOfAnotherTypeDoNotCount() throws {
        let pkginfo = try parse("""
        <key>name</key><string>Firefox</string>
        <key>version</key><real>1.5</real>
        <key>installer_item_size</key><string>2048</string>
        <key>autoremove</key><string>true</string>
        """)
        #expect(pkginfo.version == nil)
        #expect(pkginfo.installerItemSize == nil)
        #expect(!pkginfo.autoremove)
    }

    /// 1 and 0 can stand for true and false
    @Test func integersCanBeBooleans() throws {
        #expect(try parse("<key>OnDemand</key><integer>1</integer>").onDemand)
        #expect(try !parse("<key>OnDemand</key><integer>0</integer>").onDemand)
    }

    @Test func relatedItemsCanBeAString() throws {
        let pkginfo = try parse("""
        <key>requires</key><string>A</string>
        <key>update_for</key><string>B</string>
        """)
        #expect(pkginfo.requiredItemNames == ["A"])
        #expect(pkginfo.requires == nil)
        #expect(pkginfo.updateFor == ["B"])
    }

    /// One item of the wrong type makes Munki ignore the whole list
    @Test func listsWithAnotherTypeAreIgnored() throws {
        let pkginfo = try parse("""
        <key>requires</key><array><string>A</string><integer>1</integer></array>
        <key>update_for</key><array><string>B</string><true/></array>
        <key>installs</key><array><dict/><string>x</string></array>
        <key>receipts</key><array><string>x</string></array>
        """)
        #expect(pkginfo.requiredItemNames == [])
        #expect(pkginfo.updateFor == [])
        #expect(pkginfo.installs == nil)
        #expect(pkginfo.receipts == nil)
    }

    @Test func unknownKeysAreKept() {
        var pkginfo: PkgInfo = ["name": "Firefox", "our_own_key": ["a": 1]]
        pkginfo["another"] = true
        #expect((pkginfo.plist["our_own_key"] as? [String: Int]) == ["a": 1])
        #expect(pkginfo["another"] as? Bool == true)
        #expect(pkginfo.plist.count == 3)
    }

    @Test func emptyIconNameCountsAsMissing() {
        #expect((["icon_name": ""] as PkgInfo).iconName == nil)
        #expect((["icon_name": 1] as PkgInfo).iconName == nil)
        #expect((["icon_name": "Foo.png"] as PkgInfo).iconName == "Foo.png")
    }

    @Test func oldUnattendedKeysStillWork() {
        #expect((["forced_install": true] as PkgInfo).unattendedInstall)
        #expect((["unattended_install": true] as PkgInfo).unattendedInstall)
        #expect((["forced_uninstall": true] as PkgInfo).unattendedUninstall)
        #expect(!(["forced_install": true] as PkgInfo).unattendedUninstall)
    }

    @Test func installsItemsSayWhichKeyHasTheVersion() {
        let usual: InstallsItem = ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "100"]
        #expect(usual.version == "1.0")
        #expect(!usual.hasVersionComparisonKey)

        let other: InstallsItem = [
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "100",
            "version_comparison_key": "CFBundleVersion",
        ]
        #expect(other.version == "100")
        #expect(other.bundleShortVersion == "1.0")
        #expect(other.hasVersionComparisonKey)
    }
}
