//
//  reports.swift
//  munki
//
//  Created by Greg Neagle on 7/1/24.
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

/// A Singleton class to manage reports
/// `@unchecked Sendable` because its lock guards everything that changes.
final class Report: @unchecked Sendable {
    static let shared = Report()

    private var report: PlistDict

    /// guards changes to the report by downloads that run at the same time
    private let lock = NSLock()

    /// Where the messages are that were added by whileCaching()
    private var cachingDepth = 0
    private var messagesWhileCaching = [String: [Int]]()

    private init() {
        report = PlistDict()
    }

    func record(_ value: Any, to key: String) {
        lock.lock()
        defer { lock.unlock() }
        report[key] = value
    }

    func retrieve(key: String) -> Any? {
        lock.lock()
        defer { lock.unlock() }
        return report[key]
    }

    func add(string newValue: String, to key: String) {
        lock.lock()
        defer { lock.unlock() }
        if cachingDepth > 0 {
            messagesWhileCaching[key, default: []].append((report[key] as? [String])?.count ?? 0)
        }
        if var value = report[key] as? [String] {
            value.append(newValue)
            report[key] = value
        } else {
            report[key] = [newValue]
        }
    }

    func add(dict newValue: PlistDict, to key: String) {
        lock.lock()
        defer { lock.unlock() }
        if var value = report[key] as? [PlistDict] {
            value.append(newValue)
            report[key] = value
        } else {
            report[key] = [newValue]
        }
    }

    /// Use this to get something that we then keep for the rest of the run. It
    /// notes the errors and warnings this gives, because getting it a second
    /// time won't repeat them.
    func whileCaching<T>(_ work: () throws -> T) rethrows -> T {
        changeCachingDepth(by: 1)
        defer { changeCachingDepth(by: -1) }
        return try work()
    }

    func whileCaching<T>(_ work: () async throws -> T) async rethrows -> T {
        changeCachingDepth(by: 1)
        defer { changeCachingDepth(by: -1) }
        return try await work()
    }

    private func changeCachingDepth(by change: Int) {
        lock.lock()
        defer { lock.unlock() }
        cachingDepth += change
    }

    /// Returns the positions in the list for the given key of the messages that
    /// were added by whileCaching() since the last call
    func takeMessagesWhileCaching(for key: String) -> [Int] {
        lock.lock()
        defer { lock.unlock() }
        return messagesWhileCaching.removeValue(forKey: key) ?? []
    }

    /// Returns path to report file
    func reportFile() -> String {
        return managedInstallsDir(subpath: "ManagedInstallReport.plist")
    }

    /// Saves our report
    func save() {
        // don't hold the lock below, since logging an error changes the report
        let currentReport = lock.withLock { report }
        do {
            try writePlist(currentReport, toFile: reportFile())
        } catch {
            DisplayAndLog.main.error(
                "Failed to write ManagedInstallReport.plist: \(error)"
            )
        }
    }

    /// Read report data from file
    func read() {
        do {
            if let savedReport = try readPlist(fromFile: reportFile()) {
                replace(with: savedReport as? PlistDict ?? PlistDict())
            }
        } catch {
            replace(with: PlistDict())
        }
    }

    private func replace(with newReport: PlistDict) {
        lock.lock()
        defer { lock.unlock() }
        report = newReport
    }

    /// Archive current report file
    func archiveReport() {
        let display = DisplayAndLog.main
        let reportFile = managedInstallsDir(subpath: "ManagedInstallReport.plist")
        if !pathExists(reportFile) {
            // nothing to do
            return
        }
        let dateformatter = DateFormatter()
        dateformatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let timestamp = dateformatter.string(from: Date())
        let archiveName = "ManagedInstallReport-\(timestamp).plist"
        let archiveDir = managedInstallsDir(subpath: "Archives")
        if !pathExists(archiveDir) {
            do {
                try FileManager.default.createDirectory(atPath: archiveDir, withIntermediateDirectories: false)
            } catch {
                display.warning("Could not create report archive directory: \(error.localizedDescription)")
            }
        }
        let fullArchivePath = (archiveDir as NSString).appendingPathComponent(archiveName)
        do {
            try FileManager.default.moveItem(atPath: reportFile, toPath: fullArchivePath)
        } catch {
            display.warning("Could not archive report: \(error.localizedDescription)")
        }
        // now keep number of archived reports to 100 or fewer
        let directoryURL = URL(fileURLWithPath: archiveDir)
        do {
            let contents = try
                FileManager.default.contentsOfDirectory(
                    at: directoryURL,
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
                )
                .filter { $0.lastPathComponent.hasPrefix("ManagedInstallReport-") }
                .sorted(by: {
                    let date0 = try $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!
                    let date1 = try $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!
                    return date0.compare(date1) == .orderedDescending
                })
            if contents.count > 100 {
                for item in contents[100...] {
                    do {
                        try FileManager.default.removeItem(at: item)
                    } catch {
                        display.warning("Error removing \(item.path): \(error.localizedDescription)")
                    }
                }
            }
        } catch {
            display.warning("Error accessing archived report directory: \(error.localizedDescription)")
        }
    }
}
