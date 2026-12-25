//
//  gurlsessions.swift
//  munki
//
//  Copyright 2026 The Munki Project. All rights reserved.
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

/// Runs requests in shared URLSessions, so that requests to the same server
/// can reuse its connections, and passes each delegate call on to the Gurl
/// that started the request.
final class GurlSessions: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = GurlSessions()

    /// The options that are set per session and not per request
    private struct Configuration: Hashable {
        let ignoreSystemProxy: Bool
        let minimumTLSprotocol: tls_protocol_version_t.RawValue
    }

    /// All delegate calls arrive on this queue, one at a time
    let queue = DispatchQueue(label: "com.googlecode.munki.gurl")

    private let lock = NSLock()
    private var sessions = [Configuration: URLSession]()
    private var gurls = [ObjectIdentifier: Gurl]()

    /// Returns a new task for the request. The caller must resume it.
    func dataTask(with request: URLRequest, for gurl: Gurl) -> URLSessionDataTask {
        lock.lock()
        defer { lock.unlock() }
        let task = session(for: gurl.options).dataTask(with: request)
        gurls[ObjectIdentifier(task)] = gurl
        return task
    }

    /// Makes later requests use new connections. Needed when the available
    /// client certificates change, because an open connection keeps the
    /// identity it was opened with. Requests in progress are not affected.
    func reset() {
        lock.lock()
        let oldSessions = sessions.values
        sessions = [:]
        lock.unlock()
        for session in oldSessions {
            session.finishTasksAndInvalidate()
        }
    }

    /// Caller must hold the lock
    private func session(for options: GurlOptions) -> URLSession {
        let key = Configuration(
            ignoreSystemProxy: options.ignoreSystemProxy,
            minimumTLSprotocol: options.minimumTLSprotocol.rawValue
        )
        if let session = sessions[key] {
            return session
        }
        let configuration = URLSessionConfiguration.default
        if options.ignoreSystemProxy {
            // An empty dictionary means no proxies. macOS ignores
            // kCFNetworkProxiesHTTPEnable when it is false, and still uses
            // the system proxies.
            configuration.connectionProxyDictionary = [:]
        }
        configuration.tlsMinimumSupportedProtocolVersion = options.minimumTLSprotocol
        let delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.underlyingQueue = queue
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
        sessions[key] = session
        return session
    }

    private func gurl(for task: URLSessionTask) -> Gurl? {
        lock.lock()
        defer { lock.unlock() }
        return gurls[ObjectIdentifier(task)]
    }

    // MARK: delegate methods

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        lock.lock()
        let gurl = gurls.removeValue(forKey: ObjectIdentifier(task))
        lock.unlock()
        gurl?.didComplete(error: error)
    }

    func urlSession(
        _: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard let gurl = gurl(for: dataTask) else {
            completionHandler(.cancel)
            return
        }
        gurl.didReceive(response: response, completionHandler: completionHandler)
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        gurl(for: dataTask)?.didReceive(data: data)
    }

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let gurl = gurl(for: task) else {
            completionHandler(nil)
            return
        }
        gurl.willRedirect(to: request, completionHandler: completionHandler)
    }

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard let gurl = gurl(for: task) else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        gurl.didReceive(challenge: challenge, completionHandler: completionHandler)
    }
}
