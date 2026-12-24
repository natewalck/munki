//
//  mschtml.swift
//  Managed Software Center
//
//  Created by Greg Neagle on 6/15/18.
//  Copyright © 2018-2026 The Munki Project. All rights reserved.
//

import Cocoa

func interfaceTheme() -> String {
    // Returns "dark" if using Dark Mode, otherwise "light"
    let appearanceDescription = NSApplication.shared.effectiveAppearance.debugDescription.lowercased()
    if appearanceDescription.contains("dark") {
        return "dark"
    }
    return "light"
}


func getRawTemplate(_ template_name: String) -> String {
    // return a raw html template.
    let customTemplatesPath = NSString.path(withComponents: [html_dir(), "custom/templates"])
    let resourcesPath = Bundle.main.resourcePath ?? ""
    let defaultTemplatesPath = NSString.path(withComponents: [resourcesPath, "templates"])
    for directory in [customTemplatesPath, defaultTemplatesPath] {
        let templatePath = NSString.path(withComponents: [directory, template_name])
        var fileContents = ""
        if FileManager.default.fileExists(atPath: templatePath) {
            do {
                fileContents = try NSString(
                    contentsOfFile: templatePath, encoding: String.Encoding.utf8.rawValue) as String
            } catch {
                return ""
            }
            return fileContents
        }
    }
    return ""
}

func getTemplate(_ template_name: String) -> Template {
    // return a Template object containing our html template
    return Template(getRawTemplate(template_name))
}

func buildPage(_ filename: String) throws {
    // Updates is the only page of ours that is still a web page
    msc_debug_log("build_page for \(filename)")
    if filename == "updates.html" {
        try buildUpdatesPage()
    }
}

func writePage(name: String, html: String) throws {
    // write html to page_name in our local html directory
    let html_file = NSString.path(withComponents: [html_dir(), name])
    try html.write(toFile: html_file, atomically: true, encoding: .utf8)
}

func assemblePage(fromTemplate template_name: String,
                   usingItem pageItem: GenericItem,
                   additionalTemplates additional_subs: BaseItem = BaseItem() ) -> String {
    // Returns HTML for our page from one or more templates
    // and a dictionary of keys and values
    // add current appearance style/theme
    pageItem["data_theme"] = interfaceTheme()
    // make sure our general labels are present
    pageItem.addGeneralLabels()
    // get our main template
    let main_page = getTemplate(template_name)
    // incorporate any sub-templates
    let html_template = Template(main_page.substitute(additional_subs))
    // now substitute page variables
    return html_template.substitute(pageItem)
}

func generatePage(named page_name: String,
                  fromTemplate template_name: String,
                  usingItem pageItem: GenericItem,
                  additionalTemplates additional_subs: BaseItem = BaseItem()) throws {
    // Assembles HTML and writes the page to page_name in our local html directory
    msc_debug_log("generate_page for \(page_name)")
    let html = assemblePage(fromTemplate: template_name,
                            usingItem: pageItem,
                            additionalTemplates: additional_subs)
    try writePage(name: page_name, html: html)
}

func escapeQuotes(_ text: String) -> String {
    //Escape single and double-quotes for JavaScript
    return text.replacingOccurrences(of: "'", with: "\\'").replacingOccurrences(of: "\"", with: "\\\"")
}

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
    func escapeAndQuoteCommonFields() {
        // Adds _escaped and _quoted versions of several commonly-used fields
        my["name_escaped"] = escapeHTML(self["name"] as? String ?? "")
        my["name_quoted"] = escapeQuotes(self["name"] as? String ?? "")
        my["display_name_escaped"] = escapeHTML(self["display_name"] as? String ?? "")
        my["developer_escaped"] = escapeHTML(self["developer"] as? String ?? "")
        my["display_version_escaped"] = escapeHTML(self["display_version"] as? String ?? "")
        if status == .willBeRemoved {
            my["display_version_escaped_and_size"] = ""
        } else {
            let intSize = my["installed_size"] as? Int ?? 0
            let size = my["size"] as? String ?? ""
            if intSize == 0 || size.isEmpty {
                my["display_version_escaped_and_size"] = my["display_version_escaped"] as? String ?? ""
            } else {
                my["display_version_escaped_and_size"] = (my["display_version_escaped"] as? String ?? "") + " • " + size
            }
        }
    }

    func addGeneralLabels() {
        // adds localized labels for Software, Categories, My Items and Updates to html pages
        my["SoftwareLabel"] = MSCLocalizedString("Software", comment: "Software label")
        my["CategoriesLabel"] = MSCLocalizedString("Categories", comment: "Categories label")
        my["MyItemsLabel"] = MSCLocalizedString("My Items", comment: "My Items label")
        my["UpdatesLabel"] = MSCLocalizedString("Updates", comment: "Updates label")
    }

}

func buildItemListHTML(_ items: [GenericItem],
                       template: String = "list_item_template.html",
                       sort: Bool = true) -> String {
    var item_html = ""
    var sorted_items: [GenericItem] = []
    let item_template = getTemplate(template)
    if sort {
        // sort items by display_name_lowercase
        sorted_items = items.sorted(by:
            { $0["display_name_lower"] as? String ?? "" < $1["display_name_lower"] as? String ?? "" })
    } else {
        sorted_items = items
    }
    for item in sorted_items {
        item.escapeAndQuoteCommonFields()
        let category_and_developer = item["category_and_developer"] as? String ?? ""
        item["category_and_developer_escaped"] = escapeHTML(category_and_developer)
        item_html += item_template.substitute(item)
    }
    return item_html
}


func buildUpdatesPage() throws {
    // available/pending updates
    if (NSApp.delegate! as! AppDelegate).mainWindowController._update_in_progress {
        try buildUpdateStatusPage()
        return
    }
    var show_additional_updates = true
    if (NSApp.delegate! as! AppDelegate).mainWindowController.weShouldBeObnoxious() {
        show_additional_updates = false
    }
    
    var apple_update_list = [UpdateItem]()
    for var item in getAppleUpdates() {
        item["developer"] = "Apple"
        item["status"] = ItemStatus.willBeInstalled.rawValue
        item["apple_update"] = true
        item["note"] = ""
        apple_update_list.append(UpdateItem(item))
    }

    let item_list = getEffectiveUpdateList()
    for item in item_list {
        item["added_class"] = ""
        if item["note"] == nil {
            item["note"] = ""
        }
        if item["uninstall_only"] as? Bool ?? false {
            item["hide_cancel_button"] = ""
        }
    }
    let update_names = item_list.map({$0["name"] as? String ?? ""})
    let problem_updates = getProblemItems()
    for item in problem_updates {
        item["added_class"] = ""
        item["hide_cancel_button"] = "hidden"
    }
    var other_updates = [OptionalItem]()
    if show_additional_updates {
        // find any optional installs with update available
        // that aren't already in our list of updates
        other_updates = getOptionalInstallItems().filter(
            { $0.status == .updateAvailable &&
                !update_names.contains($0["name"] as? String ?? "")
            }
        )
        // find any listed optional install updates that require a higher OS
        // or have insufficient disk space or other blockers (because they have a
        // note)
        let blocked_optional_updates = getOptionalInstallItems().filter(
            {
                ($0.status == .installed &&
                 !(($0["note"] as? String ?? "").isEmpty))
            }
        )
        for item in blocked_optional_updates {
            item["hide_cancel_button"] = "hidden"
        }
        other_updates += blocked_optional_updates
        for item in other_updates {
            item["added_class"] = ""
        }
    }
    var optional_uninstall_items = [OptionalItem]()
    if show_additional_updates {
        optional_uninstall_items = getOptionalInstallItems().filter(
            { ($0["uninstall_only"] as? Bool ?? false) &&
              $0.status == .installed }
        )
        for item in optional_uninstall_items {
            item["added_class"] = ""
        }
    }
    let page = GenericItem()
    page["update_rows"] = ""
    page["apple_update_rows"] = ""
    page["hide_apple_updates"] = "hidden"
    page["hide_progress_spinner"] = "hidden"
    page["hide_problem_updates"] = "hidden"
    page["hide_other_updates"] = "hidden"
    page["hide_optional_uninstalls"] = "hidden"
    page["optional_uninstall_rows"] = ""
    page["install_all_button_classes"] = ""
    
    if apple_update_list.isEmpty,
       item_list.isEmpty,
       other_updates.isEmpty,
       problem_updates.isEmpty,
       optional_uninstall_items.isEmpty
    {
        let status_results_template = getTemplate("status_results_template.html")
        let alert = BaseItem()
        alert["primary_status_text"] = MSCLocalizedString(
            "Your software is up to date.", comment: "No Pending Updates primary text")
        alert["secondary_status_text"] = MSCLocalizedString(
            "There is no new software for your computer at this time.",
            comment: "No Pending Updates secondary text")
        alert["hide_progress_bar"] = "hidden"
        alert["progress_bar_value"] = ""
        page["update_rows"] = status_results_template.substitute(alert)
    } else {
        if !apple_update_list.isEmpty {
            page["apple_update_count"] = appleUpdateCountMessage(apple_update_list.count)
            page["apple_update_warning_text"] = getWarningText(forAppleUpdates: true)
            page["show_apple_updates_label"] = MSCLocalizedString(
                "Show", comment: "Show Apple updates button title")
            page["hide_apple_updates"] = ""
            page["apple_update_rows"] = buildItemListHTML(
                apple_update_list, template: "apple_item_template.html", sort: false)
        }
        if !item_list.isEmpty {
            page["update_rows"] = buildItemListHTML(
                item_list, template: "update_item_template.html", sort: false)
        }
    }
    
    let count = item_list.count
    // in Python was count = len([item for item in item_list if item['status'] != 'problem-item'])
    page["update_count"] = updateCountMessage(count, appleUpdateCount: apple_update_list.count)
    page["install_btn_label"] = getInstallAllButtonTextForCount(count)
    page["warning_text"] = getWarningText()
    
    // build problem updates table
    page["problem_updates_header_message"] = MSCLocalizedString(
        "Problem updates", comment: "Problem Updates label")
    page["problem_update_rows"] = ""
    if !problem_updates.isEmpty {
        page["hide_problem_updates"] = ""
        page["problem_update_rows"] = buildItemListHTML(
            problem_updates, template: "update_item_template.html")
    }
    
    // build other available updates table
    page["other_updates_header_message"] = MSCLocalizedString(
        "Other available updates",
        comment: "Other Available Updates label")
    page["other_update_rows"] = ""
    if !other_updates.isEmpty {
        page["hide_other_updates"] = ""
        page["other_update_rows"] = buildItemListHTML(
            other_updates, template: "update_item_template.html")
    }

    // build suggested removals (optional_uninstalls) table
    page["optional_uninstalls_header_message"] = MSCLocalizedString(
        "Suggested removals",
        comment: "Optional Uninstalls label")
    page["optional_uninstalls_more_info_text"] = MSCLocalizedString(
        "These items are no longer recommended or supported by your organization. You should consider removing them.",
        comment: "Optional Uninstalls more info text"
    )
    if !optional_uninstall_items.isEmpty {
        page["hide_optional_uninstalls"] = ""
        page["optional_uninstall_rows"] = buildItemListHTML(
            optional_uninstall_items, template: "update_item_template.html")
    }

    let additional_templates = BaseItem(["footer": getRawTemplate("footer_template.html")])
    try generatePage(named: "updates.html",
                     fromTemplate: "updates_template.html",
                     usingItem: page,
                     additionalTemplates: additional_templates)
}

func buildUpdateStatusPage() throws {
    // generates our update status page
    let status_title_default = MSCLocalizedString("Checking for updates...",
                                                 comment: "Checking For Updates message")
    let page = GenericItem()
    page["update_rows"] = ""
    page["hide_progress_spinner"] = ""
    page["hide_apple_updates"] = "hidden"
    page["hide_problem_updates"] = "hidden"
    page["hide_other_updates"] = "hidden"
    page["other_updates_header_message"] = ""
    page["other_update_rows"] = ""
    page["hide_optional_uninstalls"] = "hidden"
    page["optional_uninstalls_header_message"] = ""
    page["optional_uninstall_rows"] = ""
    
    // don't like this bit as it ties us to a different object
    guard let status_controller = (NSApp.delegate as? AppDelegate)?.statusController else {
        msc_debug_log("Could not get statusController object in buildUpdateStatusPage")
        return
    }
    guard let main_window_controller = (NSApp.delegate as? AppDelegate)?.mainWindowController else {
        msc_debug_log("Could not get mainWindowController object in buildUpdateStatusPage")
        return
    }
    let status_results_template = getTemplate("status_results_template.html")
    let alert = BaseItem()
    if status_controller._status_message.isEmpty {
        alert["primary_status_text"] = MSCLocalizedString("Update in progress.",
                                                         comment: "Update In Progress primary text")
    } else {
        alert["primary_status_text"] = status_controller._status_message
    }
    if status_controller._status_detail.isEmpty {
        alert["secondary_status_text"] = "&nbsp;"
    } else {
        alert["secondary_status_text"] = status_controller._status_detail
    }
    alert["hide_progress_bar"] = ""
    if status_controller._status_percent < 0 {
        alert["progress_bar_attributes"] = "class=\"indeterminate\""
    } else {
        alert["progress_bar_attributes"] = "style=\"width: \(status_controller._status_percent)%\""
    }
    page["update_rows"] = status_results_template.substitute(alert)
    
    var install_all_button_classes = [String]()
    if status_controller._status_stopBtnHidden {
        install_all_button_classes.append("hidden")
    }
    if status_controller._status_stopBtnDisabled {
        install_all_button_classes.append("disabled")
    }
    page["install_all_button_classes"] = install_all_button_classes.joined(separator: " ")
    
    // don't like this bit as it ties us to yet another object
    page["update_count"] = !main_window_controller._status_title.isEmpty ? main_window_controller._status_title : status_title_default
    page["install_btn_label"] = MSCLocalizedString("Cancel", comment: "Cancel button title/short action text")
    page["warning_text"] = ""

    let additional_templates = BaseItem(["footer": getRawTemplate("footer_template.html")])
    try generatePage(named: "updates.html",
                     fromTemplate: "updates_template.html",
                     usingItem: page,
                     additionalTemplates: additional_templates)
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
            warning_text += " &bull; " + restart_text
        }
    }
    return warning_text
}
