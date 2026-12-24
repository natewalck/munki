//
//  mschtml.swift
//  Managed Software Center
//
//  Created by Greg Neagle on 6/15/18.
//  Copyright © 2018-2026 The Munki Project. All rights reserved.
//

import Cocoa

func escapeHTML(_ text: String) -> String {
    // Convert some problematic characters to entities
    let html_escape_table = [
        ["&",  "&amp;"],
        ["\"", "&quot;"],
        ["'",  "&#39;"],
        [">",  "&gt;"],
        ["<",  "&lt;"],
    ]
    var mutable_text = text
    for subs in html_escape_table {
        mutable_text = mutable_text.replacingOccurrences(of: subs[0], with: subs[1])
    }
    return mutable_text
}

extension GenericItem {
    func addGeneralLabels() {
        // adds localized labels for Software, Categories, My Items and Updates to pages
        my["SoftwareLabel"] = MSCLocalizedString("Software", comment: "Software label")
        my["CategoriesLabel"] = MSCLocalizedString("Categories", comment: "Categories label")
        my["MyItemsLabel"] = MSCLocalizedString("My Items", comment: "My Items label")
        my["UpdatesLabel"] = MSCLocalizedString("Updates", comment: "Updates label")
    }

}

func getRestartActionForUpdateList(_ update_list: [GenericItem]) -> String {
    // Returns a localized overall restart action message for the list of updates
    if update_list.isEmpty {
        return ""
    }
    let restart_items = update_list.filter(
        { ($0["effective_restart_action"] as? String ?? "").contains("Restart") }
    )
    if !restart_items.isEmpty {
        // found at least one item containing 'Restart' in its RestartAction
        return MSCLocalizedString("Restart Required", comment: "Restart Required title")
    }
    let logout_items = update_list.filter(
        { ($0["effective_restart_action"] as? String ?? "").contains("Logout") }
    )
    if !logout_items.isEmpty {
        // found at least one item containing 'Logout' in its RestartAction
        return MSCLocalizedString("Logout Required", comment: "Logout Required title")
    }
    return ""
}

func getWarningText(forAppleUpdates: Bool = false) -> String {
    // Return localized text warning about forced installs and/or
    // logouts and/or restarts
    var warning_text = ""
    let item_list = if forAppleUpdates {
        getAppleUpdates().map {
            GenericItem($0)
        }
    } else {
        getEffectiveUpdateList()
    }
    
    if !forAppleUpdates,
       let forced_install_date = earliestForceInstallDate()
    {
        let date_str = stringFromDate(forced_install_date)
        let forced_date_text = MSCLocalizedString(
            "One or more items must be installed by %@",
            comment: "Forced Install Date summary")
        warning_text = NSString(format: forced_date_text as NSString, date_str) as String
    } else if forAppleUpdates && shouldAggressivelyNotifyAboutAppleUpdates() {
        warning_text = MSCLocalizedString(
            "One or more important Apple updates must be installed",
            comment: "Pending Apple Updates warning"
        )
    }
    let restart_text = getRestartActionForUpdateList(item_list)
    if !restart_text.isEmpty {
        if warning_text.isEmpty {
            warning_text = restart_text
        } else {
            warning_text += " • " + restart_text
        }
    }
    return warning_text
}
