//
//  ProcessesTests.swift
//  MSCTests
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Testing

struct ProcessesTests {
    private func isRunning(_ processList: String) -> Bool {
        return pythonScriptRunning(["managedsoftwareupdate", "managedsoftwareupdate.py"], inProcessList: processList)
    }

    @Test func findsAScriptThatPythonRuns() {
        #expect(isRunning("/sbin/launchd\n/usr/local/munki/munki-python /usr/local/munki/managedsoftwareupdate --auto\n"))
        #expect(isRunning("/Library/Python.framework/MacOS/Python /usr/local/munki/managedsoftwareupdate.py"))
    }

    @Test func ignoresOtherProcesses() {
        #expect(!isRunning(""))
        #expect(!isRunning("python"))
        #expect(!isRunning("/usr/bin/vim /usr/local/munki/managedsoftwareupdate"))
        #expect(!isRunning("/usr/bin/python3 /tmp/other.py managedsoftwareupdate"))
    }
}
