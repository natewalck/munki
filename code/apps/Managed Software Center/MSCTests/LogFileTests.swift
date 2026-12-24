//
//  LogFileTests.swift
//  MSCTests
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation
import Testing

struct LogFileTests {
    private let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("LogFileTests-\(UUID().uuidString).log")

    private func append(_ text: Data) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: text)
        try handle.close()
    }

    private func append(_ text: String) throws {
        try append(Data(text.utf8))
    }

    @Test func readsLinesAndWhatIsAddedLater() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("one\n\ntwo\n".utf8).write(to: url)
        let log = LogFile(url: url)
        #expect(log.readNewLines())
        #expect(log.lines == ["one", "", "two"])
        #expect(!log.readNewLines())

        try append("thr")
        #expect(log.readNewLines())
        #expect(log.lines == ["one", "", "two", "thr"])
        try append("ee\nfour\n")
        #expect(log.readNewLines())
        #expect(log.lines == ["one", "", "two", "three", "four"])
    }

    @Test func readsCharactersThatArriveInParts() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let text = Data("Café\n".utf8)
        try text.prefix(4).write(to: url)
        let log = LogFile(url: url)
        #expect(log.readNewLines())
        try append(text.dropFirst(4))
        #expect(log.readNewLines())
        #expect(log.lines == ["Café"])
    }

    @Test func continuesInTheNewFileAfterRotation() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let log = LogFile(url: url)
        #expect(!log.readNewLines())
        try Data("old".utf8).write(to: url)
        #expect(log.readNewLines())

        let rotated = url.appendingPathExtension("1")
        defer { try? FileManager.default.removeItem(at: rotated) }
        try FileManager.default.moveItem(at: url, to: rotated)
        #expect(!log.readNewLines())
        try Data("new\n".utf8).write(to: url)
        #expect(log.readNewLines())
        #expect(log.lines == ["old", "new"])
    }
}
