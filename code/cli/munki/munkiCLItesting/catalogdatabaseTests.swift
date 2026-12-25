//
//  catalogdatabaseTests.swift
//  munki
//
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

struct catalogDatabaseTests {
    private func match(_ pkginfo: PlistDict) async throws -> String? {
        let catalog: [PlistDict] = [
            ["name": "No version"],
            ["name": "Old", "version": "1.9", "installer_item_hash": "abc", "installer_item_location": "apps/Foo-1.9.pkg",
             "receipts": [["packageid": "a", "version": "1.9"], ["packageid": "b", "version": "1"]],
             "installs": [["type": "application", "path": "/Applications/Foo.app"]]],
            ["name": "New", "version": "1.10", "installer_item_hash": "def", "installer_item_location": "apps/Foo-1.10.pkg",
             "receipts": [["packageid": "a", "version": "1.10"], ["packageid": "b", "version": "1"]],
             "installs": [["type": "application", "path": "/Applications/Foo.app"]]],
            ["name": "Partial", "version": "9", "receipts": [["packageid": "a", "version": "9"]]],
        ]
        let repo = try InMemoryRepo(["catalogs/all": catalog])
        return await findMatchingPkginfo(repo, PkgInfo(pkginfo))?.name
    }

    @Test func matchesByHashFirst() async throws {
        #expect(try await match(["installer_item_hash": "abc", "installer_item_location": "Foo.pkg"]) == "Old")
    }

    @Test func matchesLatestWithTheSameReceipts() async throws {
        #expect(try await match(["receipts": [["packageid": "a"], ["packageid": "b"]]]) == "New")
        #expect(try await match(["receipts": [["packageid": "a"], ["packageid": "c"]]]) == nil)
    }

    /// The latest is chosen by the version of the first receipt, so a tie goes to the first item
    @Test func comparesVersionsOfTheFirstReceipt() async throws {
        #expect(try await match(["receipts": [["packageid": "b"], ["packageid": "a"]]]) == "Old")
    }

    /// An id that isn't a string still counts, so these are not the same set of receipts
    @Test func receiptWithAnInvalidIDPreventsAMatch() async throws {
        #expect(try await match(["receipts": [["packageid": "a"], ["packageid": "b"], ["packageid": 3]]]) == nil)
        #expect(try await match(["receipts": [["packageid": "a"], ["packageid": "b"], ["version": "3"]]]) == "New")
    }

    @Test func matchesLatestApplication() async throws {
        #expect(try await match(["installs": [["type": "application", "path": "/Applications/Foo.app"]]]) == "New")
    }

    @Test func matchesLatestInstallerItemName() async throws {
        #expect(try await match(["installer_item_location": "elsewhere/Foo.pkg"]) == "New")
        #expect(try await match(["installer_item_location": "Bar.pkg"]) == nil)
    }
}
