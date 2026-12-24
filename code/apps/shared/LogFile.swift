//
//  LogFile.swift
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

/// Reads the lines of a log file, and the lines that are added to it later
final class LogFile {
    let url: URL
    private(set) var lines: [String] = []

    private var fileHandle: FileHandle?
    private var fileNumber: Int?
    /// What was read after the last line break. It is also the last of the lines.
    private var partialLine = Data()

    init(url: URL) {
        self.url = url
    }

    /// Returns true if there is new text.
    func readNewLines() -> Bool {
        if fileHandle == nil {
            open()
        }
        var data = read()
        if data.isEmpty, wasReplaced {
            // the log was rotated
            partialLine = Data()
            open()
            data = read()
        }
        guard !data.isEmpty else { return false }
        add(data)
        return true
    }

    private func open() {
        fileHandle = try? FileHandle(forReadingFrom: url)
        fileNumber = currentFileNumber
    }

    private func read() -> Data {
        return (try? fileHandle?.readToEnd()) ?? Data()
    }

    private var currentFileNumber: Int? {
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? Int
    }

    private var wasReplaced: Bool {
        guard let newFileNumber = currentFileNumber else { return false }
        return newFileNumber != fileNumber
    }

    private func add(_ data: Data) {
        if !partialLine.isEmpty {
            lines.removeLast()
        }
        var newLines = (partialLine + data).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        partialLine = Data(newLines.removeLast())
        lines += newLines.map { String(decoding: $0, as: UTF8.self) }
        if !partialLine.isEmpty {
            lines.append(String(decoding: partialLine, as: UTF8.self))
        }
    }
}
