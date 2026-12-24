//
//  MainWindowController+ItemActions.swift
//  Managed Software Center
//
//  Created by admin on 6/28/25.
//  Copyright © 2025-2026 The Munki Project. All rights reserved.
//

import Cocoa

extension MainWindowController {
    func openExternalLink(_ url: String) {
        // open a link in the default browser
        msc_debug_log("External link request: \(url)")
        if let real_url = URL(string: url) {
            NSWorkspace.shared.open(real_url)
        }
    }
    
    func downloadAnywayButtonClicked(_ item_name: String) {
        // called when the user clicks "Download anyway" on a
        // low-data-deferred update; confirm, then record the override
        msc_debug_log("User clicked Download anyway for \(item_name)")
        alert_controller.confirmDownloadAnyway(item_name)
    }
    
    func actionButtonClicked(_ item_name: String) {
        // this method is called when the user clicks
        // the Install/Remove/Cancel button in the list or detail view
        if let item = optionalItem(forName: item_name) {
            var showAlert = true
            let status = item.status
            if status == .notInstalled && item["preinstall_alert"] != nil {
                displayPreInstallUninstallAlert(item["preinstall_alert"] as? PlistDict ?? PlistDict(),
                                                action: actionButtonPerformAction,
                                                item: item_name)
            } else if status == .installed && item["preuninstall_alert"] != nil {
                displayPreInstallUninstallAlert(item["preuninstall_alert"] as? PlistDict ?? PlistDict(),
                                                action: actionButtonPerformAction,
                                                item: item_name)
            } else if status == .updateAvailable && item["preupgrade_alert"] != nil {
                displayPreInstallUninstallAlert(item["preupgrade_alert"] as? PlistDict ?? PlistDict(),
                                                action: actionButtonPerformAction,
                                                item: item_name)
            } else {
                actionButtonPerformAction(item_name)
                showAlert = false
            }
            if showAlert {
                msc_log("user", "show_alert")
            }
        } else {
            msc_debug_log(
                "User clicked Install/Remove/Upgrade/Cancel button in the list " +
                "or detail view")
            msc_debug_log("Unexpected error: Can't find item for \(item_name)")
        }
    }

}
