//
//  MainWindowController+UpdatesPage.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Cocoa

// What the buttons on the Updates page do, and how it follows the progress of an update

extension MainWindowController {
    /// Called several times a second while managedsoftwareupdate runs
    func updateProgressDidChange() {
        if _update_in_progress, let page = currentNativePage as? UpdatesPage {
            page.showProgress()
        }
    }

    /// The Update button, which can also say Update All, Check Again or Cancel
    func installButtonClicked() {
        if _update_in_progress {
            // this is now a stop/cancel button
            msc_log("user", "cancel_updates")
            if let status_controller = (NSApp.delegate as? AppDelegate)?.statusController {
                status_controller.disableStopButton()
                status_controller._status_stopBtnState = 1
            }
            stop_requested = true
            // send a notification that stop button was clicked
            let stop_request_flag_file = "/private/tmp/com.googlecode.munki.managedsoftwareupdate.stop_requested"
            if !FileManager.default.fileExists(atPath: stop_request_flag_file) {
                FileManager.default.createFile(atPath: stop_request_flag_file, contents: nil, attributes: nil)
            }
        } else if getEffectiveUpdateList().isEmpty {
            // no updates, the button must say "Check Again"
            msc_log("user", "refresh_clicked")
            checkForUpdates()
        } else {
            // we're on the Updates page, so users can see all the pending/
            // outstanding updates
            _alertedUserToOutstandingUpdates = true
            if !getAppleUpdates().isEmpty, !haveAlertedToAppleUpdates() {
                // if there are pending Apple updates, alert the user to
                // install via System Preferences
                alert_controller.alertToAppleUpdates(skipAction: "update")
                setAlertedToAppleUpdates(true)
            } else {
                updateNow()
            }
        }
    }

    func showAppleUpdatesButtonClicked() {
        setAlertedToAppleUpdates(true)
        if _obnoxiousNotificationMode {
            alert_controller.presentAppleUpdates()
        } else {
            openSoftwareUpdatePrefsPane()
        }
    }

    /// The button that adds an item to the pending updates, or takes it off them
    func updateItemButtonClicked(_ item_name: String) {
        guard let item = optionalItem(forName: item_name) else {
            msc_debug_log("Unexpected error: Can't find item for \(item_name)")
            return
        }
        if item.status == .updateAvailable, let alert = item["preupgrade_alert"] {
            displayPreInstallUninstallAlert(alert as? PlistDict ?? PlistDict(),
                                            action: changePendingUpdate,
                                            item: item_name)
        } else {
            changePendingUpdate(item_name)
        }
    }

    private func changePendingUpdate(_ item_name: String) {
        guard let item = optionalItem(forName: item_name) else {
            msc_debug_log("Unexpected error: Can't find item for \(item_name)")
            return
        }
        if !update_status_for_item(item) {
            msc_debug_log("Unexpected error: Can't update status of \(item_name)")
            return
        }
        msc_log("user", "optional_install_\(item.raw_status)", msg: item_name)
        // moves the item to its new section
        if let page = currentNativePage as? UpdatesPage {
            page.refresh(in: self, animated: true)
        }
        displayUpdateCount()
        if updateCheckNeeded() {
            // check for updates after a short delay so UI changes visually
            // complete first
            perform(#selector(checkForUpdatesSkippingAppleUpdates), with: nil, afterDelay: 1.0)
        }
    }
}
