//
//  Processes.swift
//
//  Copyright © 2018-2026 The Munki Project. All rights reserved.
//

import Foundation

/// Runs a UNIX command and returns stdout as a string
nonisolated func exec(_ command: String, args: [String] = []) -> String {
    let proc = Process()
    proc.launchPath = command
    proc.arguments = args
    let pipe = Pipe()
    proc.standardOutput = pipe
    proc.launch()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    return String(data: data, encoding: .utf8) ?? ""
}

/// Returns true if one of these Python scripts is a process in the output of `ps -o command=`
nonisolated func pythonScriptRunning(_ scriptNames: Set<String>, inProcessList processList: String) -> Bool {
    return processList.split(separator: "\n").contains { line in
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count > 1,
              parts[0].contains("/MacOS/Python") || parts[0].contains("python")
        else {
            return false
        }
        return scriptNames.contains((String(parts[1]) as NSString).lastPathComponent)
    }
}

/// Returns true if there is a running executable exactly matching the name
nonisolated func executableRunning(_ name: String) -> Bool {
    return !exec("/usr/bin/pgrep", args: ["-x", name]).isEmpty
}

/// Returns true if managedsoftwareupdate is running.
///
/// This runs commands instead of using sysctl like the tools do, since only root can read the
/// arguments of the processes of other users.
nonisolated func managedsoftwareupdateInstanceRunning() -> Bool {
    if executableRunning("managedsoftwareupdate") {
        return true
    }
    // the tools were written in Python before Munki 7
    return pythonScriptRunning(
        [".managedsoftwareupdate.py", "managedsoftwareupdate.py", "managedsoftwareupdate"],
        inProcessList: exec("/bin/ps", args: ["-eo", "command="])
    )
}
