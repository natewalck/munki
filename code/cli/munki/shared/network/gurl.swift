//
//  gurl.swift
//  munki
//
//  Created by Greg Neagle on 8/10/24.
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

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif
import Foundation

/// A simple logging function to use if none is given to Gurl
private func defaultLogger(_ message: String) {
    print(message)
}

let GURL_XATTR = "com.googlecode.munki.downloadData"

/// Some options used by Gurl
struct GurlOptions {
    var url: String
    var destinationPath: String
    var additionalHeaders: [String: String]?
    var username: String?
    var password: String?
    var followRedirects: String = "none"
    var ignoreSystemProxy: Bool = false
    var canResume: Bool = false
    var downloadOnlyIfChanged: Bool = false
    var cacheData: [String: String]?
    var connectionTimeout: Double = 60.0
    var minimumTLSprotocol = tls_protocol_version_t.TLSv10
    var clientCertificateAcceptableCAs: [String] = []
    /// calculate the SHA-256 hash of the file as it is downloaded
    var calculateHash: Bool = false
    var throttle: DownloadThrottle?
    var log: (String) -> Void = defaultLogger // logging function
}

/// How far along a request is
struct GurlProgress: Equatable {
    var status = 0 // HTTP(S) status code
    var bytesReceived = 0
    var percentComplete = -1 // -1 if we don't know the expected size
    var done = false
}

/// A class for getting content from a URL using NSURLSession and friends.
/// GurlSessions calls the did/will methods, all on its queue.
class Gurl {
    var options: GurlOptions
    var resume = false
    var headers: [String: String]?
    var status: Int = 0 // HTTP(S) status code
    var error: NSError?
    var SSLerror: Int = 0
    /// error from writing to the destination, as opposed to an error from the connection
    private(set) var writeError: NSError?
    /// hash of the complete file, if options.calculateHash is true and the download succeeded
    private(set) var sha256: String?
    private var hasher: SHA256?
    var destination: FileHandle?
    var bytesReceived = 0
    var expectedSize = -1
    var percentComplete = -1
    var task: URLSessionTask?
    var restartFailedResume = false

    /// guards progress, and is signalled when it changes
    private let progressCondition = NSCondition()
    private var progress = GurlProgress()
    private var lastByteCountReport = 0.0

    private var isPaused = false
    private var pausedUntil = 0.0

    init(options: GurlOptions) {
        self.options = options
    }

    /// Start the connection
    func start() {
        guard !options.destinationPath.isEmpty else {
            options.log("No output file specified")
            reportProgress(done: true)
            return
        }
        guard let url = URL(string: options.url) else {
            options.log("Invalid URL specified")
            reportProgress(done: true)
            return
        }
        let request = NSMutableURLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: options.connectionTimeout
        )
        if let additionalHeaders = options.additionalHeaders {
            for (header, value) in additionalHeaders {
                request.setValue(value, forHTTPHeaderField: header)
            }
        }

        // does the file already exist? See if we can resume a partial download
        resume = false
        if options.canResume,
           let storedData = getStoredHeaders(),
           storedData["expected-length"] != nil,
           storedData.keys.contains("last-modified") || storedData.keys.contains("etag"),
           // we're allowed to resume and we have a partial file with enough
           // data to attempt a resume
           let attributes = try? FileManager.default.attributesOfItem(atPath: options.destinationPath)
        {
            resume = true
            let filesize = (attributes as NSDictionary).fileSize()
            let byteRange = "bytes=\(filesize)-"
            request.setValue(byteRange, forHTTPHeaderField: "Range")
            if options.calculateHash {
                // the hash has to cover the part we already have. Read it now,
                // while no other download has to wait for us.
                hasher = SHA256()
                hasher?.update(contentsOfFile: options.destinationPath)
            }
        }

        // if downloadOnlyIfChanged is true, set up appropriate headers
        if !resume,
           options.downloadOnlyIfChanged,
           let storedData = (options.cacheData ?? getStoredHeaders()),
           !storedData.keys.contains("expected-length")
        {
            if let lastModified = storedData["last-modified"] {
                request.setValue(lastModified, forHTTPHeaderField: "if-modified-since")
            }
            if let eTag = storedData["etag"] {
                request.setValue(eTag, forHTTPHeaderField: "if-none-match")
            }
        }

        let task = GurlSessions.shared.dataTask(with: request as URLRequest, for: self)
        self.task = task
        task.resume()
    }

    /// Cancel the request
    func cancel() {
        task?.cancel()
    }

    /// Waits until the progress differs from the given progress, or the request
    /// is complete, and returns the current progress.
    func waitForProgress(after previous: GurlProgress) -> GurlProgress {
        progressCondition.lock()
        defer { progressCondition.unlock() }
        while progress == previous, !progress.done {
            if Thread.isMainThread {
                // let anything that is waiting for the main thread run, such as
                // our signal handlers
                progressCondition.unlock()
                RunLoop.current.run(mode: .default, before: Date())
                progressCondition.lock()
                if progress == previous, !progress.done {
                    progressCondition.wait(until: Date(timeIntervalSinceNow: 0.1))
                }
            } else {
                progressCondition.wait()
            }
        }
        return progress
    }

    /// Makes the current progress available to waitForProgress()
    private func reportProgress(done: Bool = false) {
        progressCondition.lock()
        progress = GurlProgress(
            status: status,
            bytesReceived: bytesReceived,
            percentComplete: percentComplete,
            done: done
        )
        progressCondition.broadcast()
        progressCondition.unlock()
    }

    /// Returns any stored headers for destinationPath
    func getStoredHeaders() -> [String: String]? {
        if options.destinationPath.isEmpty {
            options.log("destination path is not defined")
            return nil
        }
        if !pathExists(options.destinationPath) {
            options.log("\(options.destinationPath) does not exist")
            return nil
        }
        do {
            let data = try getXattr(named: GURL_XATTR, atPath: options.destinationPath)
            if let headers = try readPlist(fromData: data) as? [String: String] {
                return headers
            } else {
                options.log("xattr plist decode failure")
                return nil
            }
        } catch {
            options.log("xattr read failure from \(options.destinationPath)")
            return nil
        }
    }

    /// Store headers dictionary as an xattr for options.destinationPath
    func storeHeaders(_ headers: [String: String]) {
        guard let data = try? plistToData(headers) else {
            options.log("header convert to plist data failure")
            return
        }
        do {
            try setXattr(
                named: GURL_XATTR,
                data: data,
                atPath: options.destinationPath
            )
        } catch {
            options.log("xattr write failure for \(options.destinationPath)")
        }
    }

    /// Normalize a dictionary of HTTP headers by converting all the key names to
    /// lower case, since HTTP header names are not case-sensitive
    func normalizeHeaderDict(_ headers: [String: String]) -> [String: String] {
        var normalizedHeaders = [String: String]()
        for (key, value) in headers {
            normalizedHeaders[key.lowercased()] = value
        }
        return normalizedHeaders
    }

    /// Record any error info from completed session
    func recordError(_ error: NSError) {
        self.error = error
        // if this was an SSL error, try to extract the SSL error code
        if let underlyingError = error.userInfo["NSUnderlyingError"] as? NSError,
           let sslCode = underlyingError.userInfo["_kCFNetworkCFStreamSSLErrorOriginalValue"] as? Int
        {
            SSLerror = sslCode
        } else {
            SSLerror = 0
        }
    }

    func removeExpectedSizeFromStoredHeaders() {
        // If a successful transfer, clear the expected size so we
        // don't attempt to resume the download next time
        if String(status).hasPrefix("2"),
           var headers = getStoredHeaders(),
           headers.keys.contains("expected-length")
        {
            headers["expected-length"] = nil
            storeHeaders(headers)
        }
    }

    /// The request is complete
    func didComplete(error: (any Error)?) {
        // The last of the data may have arrived before we could pause. Finish
        // when the limit would have let it through, or else small files would
        // not be limited at all.
        let remaining = pausedUntil - ProcessInfo.processInfo.systemUptime
        if error == nil, remaining > 0.01 {
            GurlSessions.shared.queue.asyncAfter(deadline: .now() + remaining) { [self] in
                didComplete(error: nil)
            }
            return
        }
        try? destination?.close()
        destination = nil
        if restartFailedResume {
            // we canceled a resume attempt; start over with a fresh attempt
            restartFailedResume = false
            start()
            return
        }
        if let error {
            recordError(error as NSError)
        } else if writeError == nil {
            removeExpectedSizeFromStoredHeaders()
            sha256 = hasher.map { hexString($0.finalize()) }
        }
        reportProgress(done: true)
    }

    func okToResume(downloadData: [String: String]) -> Bool {
        // returns a boolean
        guard let storedData = getStoredHeaders() else {
            options.log("No stored headers")
            return false
        }
        let storedEtag = storedData["etag"] ?? ""
        let downloadEtag = downloadData["etag"] ?? ""
        if storedEtag != downloadEtag {
            options.log("Etag doesn't match")
            options.log("storedEtag: \(storedEtag)")
            options.log("downloadEtag: \(downloadEtag)")
            return false
        }
        let storedLastModified = storedData["last-modified"] ?? ""
        let downloadLastModified = downloadData["last-modified"] ?? ""
        if storedLastModified != downloadLastModified {
            options.log("last-modified doesn't match")
            options.log("storedLastModified: \(storedLastModified)")
            options.log("downloadLastModified: \(downloadLastModified)")
            return false
        }
        let storedExpectedLength = Int(storedData["expected-length"] ?? "") ?? 0
        var downloadExpectedLength = Int(downloadData["expected-length"] ?? "") ?? 0
        if let attributes = try? FileManager.default.attributesOfItem(atPath: options.destinationPath) {
            let partialDownloadSize = Int((attributes as NSDictionary).fileSize())
            downloadExpectedLength += partialDownloadSize
        }
        if storedExpectedLength != downloadExpectedLength {
            options.log("expected-length doesn't match")
            options.log("storedExpectedLength: \(storedExpectedLength)")
            options.log("downloadExpectedLength: \(downloadExpectedLength)")
            return false
        }
        return true
    }

    /// The server has responded, but we have not received any content yet
    func didReceive(
        response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        // self.response = response // doesn't appear to be actually used
        bytesReceived = 0
        percentComplete = -1
        expectedSize = Int(response.expectedContentLength)

        var downloadData = [String: String]()
        if let response = response as? HTTPURLResponse {
            // Headers and status code only available for HTTP/S transfers
            status = response.statusCode
            if let headers = response.allHeaderFields as? [String: String] {
                let normalizedHeaders = normalizeHeaderDict(headers)
                self.headers = normalizedHeaders
                if let lastModified = normalizedHeaders["last-modified"] {
                    downloadData["last-modified"] = lastModified
                }
                if let eTag = normalizedHeaders["etag"] {
                    downloadData["etag"] = eTag
                }
            }
            downloadData["expected-length"] = String(expectedSize)
        }
        if destination == nil, !options.destinationPath.isEmpty {
            if resume, status == 206 {
                if okToResume(downloadData: downloadData),
                   let attributes = try? FileManager.default.attributesOfItem(atPath: options.destinationPath)
                {
                    // try to resume
                    options.log("Resuming download for \(options.destinationPath)")
                    // add existing file size to bytesReceived so far
                    let filesize = Int((attributes as NSDictionary).fileSize())
                    bytesReceived = filesize
                    expectedSize += filesize
                    // open file for append
                    destination = FileHandle(forWritingAtPath: options.destinationPath)
                    destination?.seekToEndOfFile()
                } else {
                    resume = false
                }
                if !resume {
                    // file on server is different than the one
                    // we have a partial for, or there was some issue
                    // cancel this and restart from the beginning
                    options.log("Can't resume download; file on server has changed")
                    completionHandler(.cancel)
                    restartFailedResume = true
                    options.log("Removing destination path")
                    try? FileManager.default.removeItem(atPath: options.destinationPath)
                    return
                }
            } else if String(status).hasPrefix("2") {
                // not resuming, just open the file for writing
                if pathExists(options.destinationPath) {
                    try? FileManager.default.removeItem(atPath: options.destinationPath)
                }
                let attrs = [
                    FileAttributeKey.posixPermissions: 0o644,
                ] as [FileAttributeKey: Any]
                FileManager.default.createFile(atPath: options.destinationPath, contents: nil, attributes: attrs)
                hasher = options.calculateHash ? SHA256() : nil
                destination = FileHandle(forWritingAtPath: options.destinationPath)
                // store some headers with the file for use if we need to resume
                // the download and for future checking if the file on the server
                // has changed
                storeHeaders(downloadData)
            }
        }
        reportProgress()
        completionHandler(.allow)
    }

    /// The server wants to redirect us
    func willRedirect(
        to request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let newURL = request.url else {
            // deny the redirect
            completionHandler(nil)
            return
        }
        if options.followRedirects == "all" {
            options.log("Allowing redirect to \(newURL)")
            // allow redirect
            completionHandler(request)
            return
        } else if newURL.scheme == "https",
                  options.followRedirects == "all" || options.followRedirects == "https"
        {
            // allow redirects to https URLs
            completionHandler(request)
            return
        }
        // If we're here either the preference was set to 'none' (or not set)
        // or the url we're forwarding on to isn't https
        options.log("Denying redirect to \(newURL)")
        completionHandler(nil)
    }

    /// The server wants us to authenticate
    func didReceive(
        challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        // Handle an authentication challenge
        let supportedAuthMethods = [
            NSURLAuthenticationMethodDefault,
            NSURLAuthenticationMethodHTTPBasic,
            NSURLAuthenticationMethodHTTPDigest,
        ]

        let protectionSpace = challenge.protectionSpace
        let host = protectionSpace.host
        let realm = protectionSpace.realm
        let authenticationMethod = protectionSpace.authenticationMethod
        options.log("Authentication challenge for Host: \(host) Realm: \(realm ?? "") AuthMethod: \(authenticationMethod)")
        if challenge.previousFailureCount > 0 {
            // we have the wrong credentials. just fail
            options.log("Previous authentication attempt failed.")
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        // Handle HTTP Basic and Digest challenge
        if let username = options.username,
           let password = options.password,
           supportedAuthMethods.contains(authenticationMethod)
        {
            options.log("Will attempt to authenticate.")
            options.log("Username: \(username) Password: \(String(repeating: "*", count: password.count))")
            let credential = URLCredential(user: username, password: password, persistence: .none)
            completionHandler(.useCredential, credential)
        } else if authenticationMethod == NSURLAuthenticationMethodClientCertificate {
            options.log("Client certificate required")
            if let credential = getClientCertCredential(
                protectionSpace: protectionSpace,
                configuredAcceptableCAs: options.clientCertificateAcceptableCAs,
                log: options.log
            ) {
                options.log("Will attempt to authenticate")
                completionHandler(.useCredential, credential)
            } else {
                options.log("Can't authenticate")
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        } else {
            // fall back to system-provided default behavior
            options.log("Allowing OS to handle authentication request")
            completionHandler(.performDefaultHandling, nil)
        }
    }

    /// We have received some content
    func didReceive(data: Data) {
        guard writeError == nil else {
            // we canceled the request, but data was already on its way
            return
        }
        if let destination {
            do {
                try destination.write(contentsOf: data)
            } catch {
                writeError = error as NSError
                cancel()
                return
            }
            hasher?.update(data: data)
        } else if let str = String(data: data, encoding: String.Encoding.utf8) {
            options.log(str)
        }
        bytesReceived += data.count
        let now = ProcessInfo.processInfo.systemUptime
        // NSURLResponseUnknownLength = -1
        if expectedSize > 0 {
            let percent = Int(Double(bytesReceived) / Double(expectedSize) * 100)
            if percent != percentComplete {
                percentComplete = percent
                reportProgress()
            }
        } else if now - lastByteCountReport >= 0.1 {
            lastByteCountReport = now
            reportProgress()
        }
        if let throttle = options.throttle {
            pause(for: throttle.pauseNeeded(afterReceiving: data.count, now: now), now: now)
        }
    }

    /// Stops accepting content for a while. The connection stays open, and the
    /// server stops sending once the network buffers are full.
    private func pause(for interval: TimeInterval, now: TimeInterval) {
        // Data can still arrive after we suspend the task, so always note the
        // new time, even if we are already paused. Don't bother suspending for
        // very short pauses; they add up until they are worth it.
        pausedUntil = now + interval
        guard !isPaused, interval > 0.05, let task else { return }
        isPaused = true
        task.suspend()
        resume(task, after: interval)
    }

    /// Resumes the task once pausedUntil has passed
    private func resume(_ task: URLSessionTask, after interval: TimeInterval) {
        GurlSessions.shared.queue.asyncAfter(deadline: .now() + interval) { [self] in
            let remaining = pausedUntil - ProcessInfo.processInfo.systemUptime
            if remaining > 0.01 {
                resume(task, after: remaining)
            } else {
                isPaused = false
                task.resume()
            }
        }
    }
}
