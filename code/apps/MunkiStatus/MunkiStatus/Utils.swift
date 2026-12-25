//
//  Utils.swift
//  MunkiStatus
//
//  Created by Greg Neagle on 5/19/18.
//  Copyright © 2018-2026 The Munki Project. All rights reserved.
//

import AppKit
import Foundation

func atLoginWindow() -> Bool {
    let consoleuser = getconsoleuser()
    if consoleuser == nil {
        return true
    }
    return (consoleuser! == "loginwindow")
}

func isBootstrapping() -> Bool {
    let fm = FileManager.default
    if fm.fileExists(atPath: CHECKANDINSTALLATSTARTUPFLAG) {
        print("Bootstrap run in progress")
        return true
    }
    return false
}

func checkForElCapPolicyBanner() -> Bool {
    // Returns True if we are running El Cap or later and there is
    // a loginwindow PolicyBanner in place
    if #available(OSX 10.10, *) {
        let os_vers = OperatingSystemVersion(majorVersion: 10, minorVersion: 10, patchVersion: 0)
        if ProcessInfo().isOperatingSystemAtLeast(os_vers) {
            let testfiles = ["/Library/Security/PolicyBanner.txt",
                             "/Library/Security/PolicyBanner.rtf",
                             "/Library/Security/PolicyBanner.rtfd"]
            let fm = FileManager.default
            for testfile in testfiles {
                if fm.fileExists(atPath: testfile) {
                    print("haveElCapPolicyBanner == true")
                    return true
                }
            }
        }
    }
    print("haveElCapPolicyBanner == false")
    return false
}

let haveElCapPolicyBanner = checkForElCapPolicyBanner()
let backdropWindowLevel = haveElCapPolicyBanner ? NSWindow.Level.screenSaver : NSWindow.Level(998)
// one above the backdrop, or the backdrop can cover the status window
let statusWindowLevel = NSWindow.Level(backdropWindowLevel.rawValue + 1)
