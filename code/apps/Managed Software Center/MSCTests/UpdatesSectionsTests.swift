//
//  UpdatesSectionsTests.swift
//  MSCTests
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation
import Testing

struct UpdatesCandidateTests {
    private func candidate(_ status: ItemStatus?, note: Bool = false, uninstallOnly: Bool = false) -> UpdatesCandidate {
        return UpdatesCandidate(name: "Firefox", status: status, hasNote: note, isUninstallOnly: uninstallOnly)
    }

    @Test func availableUpdateIsListedUntilItIsPending() {
        let item = candidate(.updateAvailable)
        #expect(item.sections(pendingNames: []) == [.otherUpdates])
        #expect(item.sections(pendingNames: ["Firefox"]).isEmpty)
        #expect(item.offersAction)
    }

    @Test func blockedUpdateIsListedWithoutAButton() {
        let item = candidate(.installed, note: true)
        #expect(item.sections(pendingNames: []) == [.otherUpdates])
        // the HTML page also listed these if an update with the same name was pending
        #expect(item.sections(pendingNames: ["Firefox"]) == [.otherUpdates])
        #expect(!item.offersAction)
    }

    @Test func suggestedRemovalIsListedWhileInstalled() {
        #expect(candidate(.installed, uninstallOnly: true).sections(pendingNames: []) == [.suggestedRemovals])
        #expect(candidate(.removalRequested, uninstallOnly: true).sections(pendingNames: ["Firefox"]).isEmpty)
        #expect(candidate(.willBeRemoved, uninstallOnly: true).sections(pendingNames: ["Firefox"]).isEmpty)
    }

    @Test func otherItemsAreNotListed() {
        for status in ItemStatus.allCases where status != .updateAvailable {
            #expect(candidate(status).sections(pendingNames: []).isEmpty, "\(status)")
        }
        #expect(candidate(nil, note: true).sections(pendingNames: []).isEmpty)
    }
}

struct UpdatesPageStateTests {
    @Test func pageWithoutItemsSaysSoftwareIsUpToDate() {
        let values = UpdatesPageState(updateCountText: "No pending updates", updateButtonText: "Check Again")
            .layoutValues()
        #expect(values["primary_status_text"] == "Your software is up to date.")
        #expect(values["update_count"] == "No pending updates")
        #expect(values["install_btn_label"] == "Check Again")
        #expect(values["show_update_button"] == "yes")
        #expect(values["checking"] == nil)
    }

    @Test(arguments: UpdatesSection.allCases)
    func pageWithItemsShowsTheirSectionOnly(section: UpdatesSection) {
        let values = UpdatesPageState(sections: [section]).layoutValues()
        #expect(values["primary_status_text"] == nil)
        for other in UpdatesSection.allCases {
            #expect(values["has_" + other.rawValue] == (other == section ? "yes" : nil))
        }
    }

    @Test func progressReplacesTheLists() {
        var state = UpdatesPageState(progress: UpdateProgress(), sections: Set(UpdatesSection.allCases),
                                     warningText: "Restart Required")
        var values = state.layoutValues()
        #expect(values["update_count"] == "Checking for updates...")
        #expect(values["primary_status_text"] == "Update in progress.")
        #expect(values["install_btn_label"] == "Cancel")
        #expect(values["warning_text"] == "")
        #expect(values["progress"] == "")
        #expect(!values.keys.contains { $0.hasPrefix("has_") })

        state.progress = UpdateProgress(title: "Updating...", message: "Installing Firefox", detail: "1 of 2",
                                        percent: 40, isStopButtonHidden: true, isStopButtonDisabled: true)
        values = state.layoutValues()
        #expect(values["update_count"] == "Updating...")
        #expect(values["primary_status_text"] == "Installing Firefox")
        #expect(values["secondary_status_text"] == "1 of 2")
        #expect(values["progress"] == "40.0")
        #expect(values["show_update_button"] == "")
        #expect(values["update_button_disabled"] == "yes")
    }
}

struct UpdateIdentifierTests {
    @Test func identifierHasNameAndVersion() {
        #expect(updateNameAndVersion(fromIdentifier: "Firefox--version-1.2") == ("Firefox", "1.2"))
        #expect(updateNameAndVersion(fromIdentifier: "Firefox--version-") == ("Firefox", ""))
        #expect(updateNameAndVersion(fromIdentifier: "Firefox") == ("Firefox", ""))
    }

    @Test func repeatedNamesGetTheirOwnIdentifiers() {
        #expect(uniqueIdentifiers(for: ["A", "B", "A", "A"]) == ["A", "B", "A#2", "A#3"])
    }
}

struct UpdatesPageLayoutTests {
    @Test func builtInLayoutHasEverySection() throws {
        let layout = try #require(NativeLayout(defaultUpdatesLayout))
        #expect(layout.placeholders.isSuperset(of: [
            "update_count", "install_btn_label", "primary_status_text", "short_action_text", "low_data_action_text",
        ]))
        #expect(layout.blocks.count == 9)
    }
}
