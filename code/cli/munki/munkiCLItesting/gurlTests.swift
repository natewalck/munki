//
//  gurlTests.swift
//  munkiCLItesting
//

import Foundation
import Testing

/// A minimal HTTP server that serves the same content for every path.
/// Supports open-ended Range requests and persistent connections.
/// `@unchecked Sendable` because its lock guards everything that changes
private final class TestHTTPServer: @unchecked Sendable {
    private let content: Data
    private let etag: String
    private let listener: Int32
    private let lock = NSLock()
    private var connections = [Int32]()
    private var requests = [String]()
    private var sentByteCount = 0
    let port: UInt16

    var connectionCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return connections.count
    }

    var receivedRequests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    /// Bytes handed to the network so far, including any still in its buffers
    var bytesSent: Int {
        lock.lock()
        defer { lock.unlock() }
        return sentByteCount
    }

    init(content: Data, etag: String = "\"1\"") throws {
        self.content = content
        self.etag = etag
        #if canImport(Darwin)
            listener = socket(AF_INET, SOCK_STREAM, 0)
        #else
            listener = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let listener = listener
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && listen(listener, 16) == 0
                    && getsockname(listener, $0, &length) == 0
            }
        }
        try #require(result)
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in
            while true {
                let connection = accept(listener, nil, nil)
                if connection < 0 { return }
                #if canImport(Darwin)
                    var on: Int32 = 1
                    setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                #endif
                lock.lock()
                connections.append(connection)
                lock.unlock()
                Thread.detachNewThread { [self] in serve(connection) }
            }
        }
    }

    func stop() {
        shutdown(listener, Int32(SHUT_RDWR))
        close(listener)
        lock.lock()
        defer { lock.unlock() }
        for connection in connections {
            shutdown(connection, Int32(SHUT_RDWR))
        }
    }

    private func serve(_ connection: Int32) {
        defer { close(connection) }
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            while let end = received.range(of: Data("\r\n\r\n".utf8)) {
                let request = String(decoding: received[..<end.lowerBound], as: UTF8.self)
                received = Data(received[end.upperBound...])
                lock.lock()
                requests.append(request)
                lock.unlock()
                if !send(responseTo(request), to: connection) { return }
            }
            let count = recv(connection, &buffer, buffer.count, 0)
            if count <= 0 { return }
            received.append(contentsOf: buffer[0 ..< count])
        }
    }

    private func responseTo(_ request: String) -> Data {
        var status = "200 OK"
        var body = content
        for line in request.lowercased().components(separatedBy: "\r\n") where line.hasPrefix("range: bytes=") {
            let start = Int(line.dropFirst("range: bytes=".count).dropLast()) ?? 0
            status = "206 Partial Content"
            body = content.subdata(in: start ..< content.count)
        }
        return Data("HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nETag: \(etag)\r\n\r\n".utf8) + body
    }

    private func send(_ data: Data, to connection: Int32) -> Bool {
        return data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                #if canImport(Darwin)
                    let flags: Int32 = 0
                #else
                    let flags = Int32(MSG_NOSIGNAL)
                #endif
                #if canImport(Darwin)
                    let sent = Darwin.send(connection, bytes.baseAddress! + offset, min(bytes.count - offset, 65536), flags)
                #else
                    let sent = Glibc.send(connection, bytes.baseAddress! + offset, min(bytes.count - offset, 65536), flags)
                #endif
                if sent <= 0 { return false }
                offset += sent
                lock.lock()
                sentByteCount += sent
                lock.unlock()
            }
            return true
        }
    }
}

@Suite(.serialized)
final class gurlTests {
    private let directory: String

    init() throws {
        directory = NSTemporaryDirectory() + "gurlTests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(atPath: directory)
    }

    private func path(_ name: String) -> String {
        return (directory as NSString).appendingPathComponent(name)
    }

    private func randomData(_ count: Int) -> Data {
        let words = (0 ... count / 8).map { _ in UInt64.random(in: .min ... .max) }
        return words.withUnsafeBytes { Data($0.prefix(count)) }
    }

    private func options(_ server: TestHTTPServer, _ name: String) -> GurlOptions {
        return GurlOptions(
            url: "http://127.0.0.1:\(server.port)/\(name)",
            destinationPath: path(name),
            ignoreSystemProxy: true,
            log: { _ in }
        )
    }

    /// Waits on a thread of its own. Swift runs all tests on a few shared
    /// threads, so blocking one of those can make timing tests elsewhere fail.
    @discardableResult
    private func finish(_ gurl: Gurl) async -> GurlProgress {
        // Gurl guards its progress with a lock
        nonisolated(unsafe) let gurl = gurl
        return await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                var progress = GurlProgress()
                while !progress.done {
                    progress = gurl.waitForProgress(after: progress)
                }
                continuation.resume(returning: progress)
            }
        }
    }

    private func sleep(seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// The hash calculated while downloading matches the file
    @Test func hashesWhileDownloading() async throws {
        let content = randomData(3_000_000)
        let server = try TestHTTPServer(content: content)
        defer { server.stop() }
        var options = options(server, "a.pkg")
        options.calculateHash = true
        let gurl = Gurl(options: options)
        gurl.start()
        let progress = await finish(gurl)
        #expect(gurl.error == nil)
        #expect(progress.status == 200)
        #expect(progress.percentComplete == 100)
        #expect(FileManager.default.contents(atPath: path("a.pkg")) == content)
        #expect(gurl.sha256 == sha256hash(data: content))
    }

    /// No hash unless asked for
    @Test func doesNotHashByDefault() async throws {
        let server = try TestHTTPServer(content: Data("hello".utf8))
        defer { server.stop() }
        let gurl = Gurl(options: options(server, "a.pkg"))
        gurl.start()
        await finish(gurl)
        #expect(gurl.error == nil)
        #expect(gurl.sha256 == nil)
    }

    /// Prepares a partial download, as an interrupted earlier run leaves it
    private func writePartial(_ content: Data, count: Int, etag: String, gurl: Gurl) throws {
        try content.prefix(count).write(to: URL(fileURLWithPath: gurl.options.destinationPath))
        gurl.storeHeaders(["etag": etag, "expected-length": String(content.count)])
    }

    /// The hash of a resumed download covers the part we already had
    @Test func hashesResumedDownload() async throws {
        let content = randomData(500_000)
        let server = try TestHTTPServer(content: content)
        defer { server.stop() }
        var options = options(server, "a.pkg")
        options.calculateHash = true
        options.canResume = true
        let gurl = Gurl(options: options)
        try writePartial(content, count: 200_000, etag: "\"1\"", gurl: gurl)
        gurl.start()
        let progress = await finish(gurl)
        #expect(progress.status == 206)
        #expect(FileManager.default.contents(atPath: path("a.pkg")) == content)
        #expect(gurl.sha256 == sha256hash(data: content))
    }

    /// If the file on the server has changed we start over, and the hash must
    /// not include the old partial file
    @Test func restartsWhenServerFileChanged() async throws {
        let content = randomData(500_000)
        let server = try TestHTTPServer(content: content, etag: "\"2\"")
        defer { server.stop() }
        var options = options(server, "a.pkg")
        options.calculateHash = true
        options.canResume = true
        let gurl = Gurl(options: options)
        try writePartial(randomData(500_000), count: 200_000, etag: "\"1\"", gurl: gurl)
        gurl.start()
        let progress = await finish(gurl)
        #expect(gurl.error == nil)
        #expect(progress.status == 200)
        #expect(FileManager.default.contents(atPath: path("a.pkg")) == content)
        #expect(gurl.sha256 == sha256hash(data: content))
    }

    /// Requests made one after the other share connections. On a busy Mac,
    /// URLSession now and then closes a connection as a response ends, so we
    /// can't expect a single one. Without sharing there would be 20.
    @Test func reusesConnections() async throws {
        let server = try TestHTTPServer(content: Data("hello".utf8))
        defer { server.stop() }
        for number in 1 ... 20 {
            let gurl = Gurl(options: options(server, "file\(number)"))
            gurl.start()
            await finish(gurl)
            #expect(gurl.error == nil)
        }
        #expect(server.receivedRequests.count == 20)
        #expect(server.connectionCount <= 10)
    }

    /// After a reset, for example because the client certificate has become
    /// available, we don't use the old connection
    @Test func resetOpensNewConnection() async throws {
        let server = try TestHTTPServer(content: Data("hello".utf8))
        defer { server.stop() }
        for name in ["a", "b"] {
            let gurl = Gurl(options: options(server, name))
            gurl.start()
            await finish(gurl)
            #expect(gurl.error == nil)
            GurlSessions.shared.reset()
        }
        #expect(server.connectionCount == 2)
    }

    /// Simultaneous downloads together stay at or below the limit
    @Test func throttleLimitsTotalOfAllDownloads() async throws {
        let content = randomData(400 * 1024)
        let server = try TestHTTPServer(content: content)
        defer { server.stop() }
        let throttle = try #require(DownloadThrottle(kBytesPerSecond: 400))
        let started = Date()
        let gurls = ["a", "b"].map { name in
            var options = options(server, name)
            options.throttle = throttle
            options.calculateHash = true
            return Gurl(options: options)
        }
        gurls.forEach { $0.start() }
        for gurl in gurls {
            await finish(gurl)
        }
        let elapsed = Date().timeIntervalSince(started)
        // 800 KB at 400 KB/sec, less 0.25 seconds of credit
        #expect(elapsed > 1.7)
        #expect(elapsed < 4)
        for gurl in gurls {
            #expect(gurl.error == nil)
            #expect(gurl.sha256 == sha256hash(data: content))
        }
    }

    /// The limit must slow down what the server sends, and not only what we
    /// write to disk
    @Test func throttleSlowsDownServer() async throws {
        let server = try TestHTTPServer(content: Data(count: 128 * 1024 * 1024))
        defer { server.stop() }
        var options = options(server, "a.pkg")
        options.throttle = DownloadThrottle(kBytesPerSecond: 512)
        let gurl = Gurl(options: options)
        gurl.start()
        try await sleep(seconds: 4)
        let sent = server.bytesSent
        gurl.cancel()
        await finish(gurl)
        #expect(sent > 0)
        // 2 MB is allowed by now. The rest is what the network buffers and
        // URLSession may hold; without a limit all 128 MB are sent by now.
        #expect(sent < 32 * 1024 * 1024)
    }

    /// A canceled download doesn't finish its pause first
    @Test func cancelEndsPause() async throws {
        let server = try TestHTTPServer(content: Data(count: 1024 * 1024))
        defer { server.stop() }
        var options = options(server, "a.pkg")
        options.throttle = DownloadThrottle(kBytesPerSecond: 1)
        let gurl = Gurl(options: options)
        gurl.start()
        try await sleep(seconds: 0.5)
        let canceled = Date()
        gurl.cancel()
        await finish(gurl)
        #expect(Date().timeIntervalSince(canceled) < 5)
    }
}
