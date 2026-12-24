//
//  cliutils.swift
//  munki
//
//  Created by Greg Neagle on 6/26/24.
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
#if canImport(Darwin)
    import Darwin

    /// Get system uptime in seconds. Uptime is paused while the device is sleeping.
    func get_uptime() -> Double {
        let uptime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW_APPROX)
        return Double(uptime) / Double(NSEC_PER_SEC)
    }

#elseif canImport(Glibc)
    import Glibc

    /// Get system uptime in seconds using CLOCK_MONOTONIC.
    func get_uptime() -> Double {
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1_000_000_000.0
    }

#elseif canImport(Musl)
    import Musl

    /// Get system uptime in seconds using CLOCK_MONOTONIC.
    func get_uptime() -> Double {
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1_000_000_000.0
    }
#endif

struct CLIResults {
    var exitcode: Int = 0
    var output: String = "" // process stdout
    var error: String = "" // process stderr
    var timedOut: Bool = false
    var failureDetail: String = "" // error text from this code
    /// false if we stopped waiting before both stdout and stderr reached end-of-file, which
    /// can happen if the process left something running that still holds the pipes open.
    /// Whatever was written after that point is missing from `output` and `error`.
    var outputComplete: Bool = true
}

enum ProcessError: Error {
    case error(description: String)
    case timeout
}

/// Runs a process and collects its output. Use it once: create it, then call one of the
/// `run` methods. Subclasses can override `processOutput` and `processError` to handle output
/// as it arrives.
///
/// Nothing here polls. The system tells us when the process exits and when its output pipes
/// close, so waiting uses no CPU time and ends as soon as the process does.
class ProcessRunner {
    /// How long to wait for stdout and stderr to close once the process has exited. A process
    /// it left running can hold them open indefinitely.
    private static let outputGracePeriod = DispatchTimeInterval.seconds(1)

    private let task = Process()
    private let stdIn: String

    private let lock = NSLock()
    private var collectedResults = CLIResults()
    private var isCollecting = true

    /// empty once the process has exited
    private let runningProcess = DispatchGroup()
    /// empty once both stdout and stderr have reached end-of-file
    private let openOutputPipes = DispatchGroup()

    var results: CLIResults {
        lock.withLock { collectedResults }
    }

    init(_ tool: String,
         arguments: [String] = [],
         environment: [String: String] = [:],
         stdIn: String = "")
    {
        self.stdIn = stdIn
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        if !environment.isEmpty {
            task.environment = environment
        }
    }

    deinit {
        // make sure the task gets terminated
        cancel()
    }

    func cancel() {
        if task.isRunning {
            task.terminate()
        }
    }

    // MARK: running

    /// Runs the process, blocking the current thread until it's done
    func run() {
        guard launch() else { return }
        let done = DispatchSemaphore(value: 0)
        whenFinished(deadline: nil) { _ in done.signal() }
        done.wait()
    }

    /// Runs the process, suspending the current task until it's done.
    /// Like the blocking version, this always waits for the process: cancelling the
    /// current task does not stop it. Use `cancel()` for that.
    func run() async {
        guard launch() else { return }
        await withCheckedContinuation { continuation in
            whenFinished(deadline: nil) { _ in continuation.resume() }
        }
    }

    /// Runs the process, throwing `ProcessError.timeout` if it takes too long.
    /// This is a separate method so the non-timeout calls don't need to worry about
    /// catching exceptions.
    /// NOTE: the timeout here is _not_ an idle timeout;
    /// it's the maximum time in seconds the process can run. Zero or less means no limit.
    func run(timeout: Int) async throws {
        // like get_uptime(), DispatchTime does not advance while the device is sleeping
        let deadline: DispatchTime? = timeout > 0 ? .now() + .seconds(timeout) : nil
        guard launch() else { return }
        let exitedInTime = await withCheckedContinuation { continuation in
            whenFinished(deadline: deadline) { continuation.resume(returning: $0) }
        }
        if !exitedInTime {
            lock.withLock {
                collectedResults.failureDetail.append("ERROR: \(task.executableURL?.path ?? "") timed out after \(timeout) seconds")
                collectedResults.exitcode = Int.max // maybe we should define a specific code
                collectedResults.timedOut = true
            }
            throw ProcessError.timeout
        }
    }

    // MARK: handling output

    /// Called with each piece of stdout. Can be overridden by subclasses.
    func processOutput(_ str: String) {
        lock.withLock {
            if isCollecting { collectedResults.output.append(str) }
        }
    }

    /// Called with each piece of stderr. Can be overridden by subclasses.
    func processError(_ str: String) {
        lock.withLock {
            if isCollecting { collectedResults.error.append(str) }
        }
    }

    /// Splits output into complete lines, and any partial line at the end
    func linesAndRemainderOf(_ str: String) -> ([String], String) {
        var lines = str.components(separatedBy: "\n")
        var remainder = ""
        if lines.count > 0, !str.hasSuffix("\n") {
            // last line of string did not end with a newline; might be a partial
            remainder = lines.last ?? ""
            lines.removeLast()
        }
        return (lines, remainder)
    }

    // MARK: internals

    /// Starts the process. Returns false (and records why) if it could not be started.
    private func launch() -> Bool {
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        let inputPipe = Pipe()
        task.standardOutput = outputPipe
        task.standardError = errorPipe
        task.standardInput = inputPipe

        // this must be set before the process starts, or we could miss the exit
        runningProcess.enter()
        task.terminationHandler = { [runningProcess] _ in runningProcess.leave() }

        do {
            try task.run()
        } catch {
            task.terminationHandler = nil
            runningProcess.leave()
            lock.withLock {
                collectedResults.failureDetail.append("error running \(task.executableURL?.path ?? "")")
                collectedResults.failureDetail.append(": \(error.localizedDescription)")
                collectedResults.exitcode = -1
            }
            return false
        }

        // These keep us alive, and the pipes drained, until end-of-file. That matters when the
        // process leaves something running: it can keep writing without blocking or failing.
        readText(from: outputPipe.fileHandleForReading) { self.processOutput($0) }
        readText(from: errorPipe.fileHandleForReading) { self.processError($0) }
        sendInput(to: inputPipe.fileHandleForWriting)
        return true
    }

    /// Calls `handler` with text from the file handle as it arrives, until end-of-file.
    /// (FileHandle's readabilityHandler does much the same, but on Linux it crashes if it's
    /// removed from within the handler, which is where we find out about end-of-file.)
    private func readText(from fileHandle: FileHandle, handler: @escaping (String) -> Void) {
        openOutputPipes.enter()
        let fileDescriptor = fileHandle.fileDescriptor
        // Don't block when we've read everything that's there. (This affects only our end.)
        _ = fcntl(fileDescriptor, F_SETFL, fcntl(fileDescriptor, F_GETFL) | O_NONBLOCK)
        let source = DispatchSource.makeReadSource(
            fileDescriptor: fileDescriptor,
            queue: .forCaller(label: "com.googlecode.munki.ProcessRunner.output")
        )
        var buffer = [UInt8](repeating: 0, count: 65536)
        var pendingData = Data()
        source.setEventHandler {
            // Read all there is. On Linux we may not be called again for data that's still
            // in the pipe when the other end closes.
            while true {
                let count = read(fileDescriptor, &buffer, buffer.count)
                if count < 0, errno == EINTR {
                    continue
                }
                if count < 0, errno == EAGAIN {
                    return // we'll be called when there's more
                }
                guard count > 0 else { // EOF on the pipe
                    source.cancel()
                    return
                }
                // the data may end partway through a character; if so, wait for the rest
                pendingData.append(contentsOf: buffer[..<count])
                if let text = String(data: pendingData, encoding: .utf8) {
                    pendingData.removeAll(keepingCapacity: false)
                    handler(text)
                }
            }
        }
        source.setCancelHandler { [openOutputPipes] in
            try? fileHandle.close()
            openOutputPipes.leave()
        }
        source.resume()
    }

    /// Writes our input, if any, to the process and then closes its stdin
    private func sendInput(to fileHandle: FileHandle) {
        guard !stdIn.isEmpty else {
            try? fileHandle.close()
            return
        }
        #if canImport(Darwin)
            // if the process exits without reading its input, fail the write
            // instead of killing this process with SIGPIPE
            _ = fcntl(fileHandle.fileDescriptor, F_SETNOSIGPIPE, 1)
        #endif
        let data = Data(stdIn.utf8)
        // this blocks if there's more input than the pipe can hold, so don't do it here
        DispatchQueue.forCaller(label: "com.googlecode.munki.ProcessRunner.input").async {
            try? fileHandle.write(contentsOf: data)
            try? fileHandle.close()
        }
    }

    /// Calls `completion` once: with true when the process has exited and its results are
    /// ready, or with false if we had to terminate it at the deadline.
    private func whenFinished(deadline: DispatchTime?, completion: @escaping (Bool) -> Void) {
        // The steps run on this queue, not in the waiting task or thread, so a busy
        // system that is slow to resume the caller can't stretch the time limits.
        let queue = DispatchQueue.forCaller(label: "com.googlecode.munki.ProcessRunner")
        runningProcess.whenEmpty(orAt: deadline, on: queue) { [self] exited in
            guard exited else {
                cancel()
                completion(false)
                return
            }
            openOutputPipes.whenEmpty(orAt: .now() + Self.outputGracePeriod, on: queue) { [self] closed in
                lock.withLock {
                    isCollecting = false
                    collectedResults.outputComplete = closed
                    collectedResults.exitcode = Int(task.terminationStatus)
                }
                completion(true)
            }
        }
    }
}

private extension DispatchQueue {
    /// Returns a serial queue that runs at no lower priority than the calling thread, which is
    /// going to wait for its work. A semaphore doesn't raise the priority of what it waits for,
    /// so on a busy system a higher priority caller could otherwise be held up.
    static func forCaller(label: String) -> DispatchQueue {
        #if canImport(Darwin)
            switch qos_class_self() {
            case QOS_CLASS_USER_INTERACTIVE:
                return DispatchQueue(label: label, qos: .userInteractive)
            case QOS_CLASS_USER_INITIATED:
                return DispatchQueue(label: label, qos: .userInitiated)
            default:
                break
            }
        #endif
        return DispatchQueue(label: label)
    }
}

private extension DispatchGroup {
    /// Calls `handler` once on `queue`, which must be serial: with true when the group becomes
    /// empty, or with false if the deadline comes first
    func whenEmpty(orAt deadline: DispatchTime?, on queue: DispatchQueue, handler: @escaping (Bool) -> Void) {
        var pendingHandler: ((Bool) -> Void)? = handler
        func finish(_ isEmpty: Bool) {
            let handler = pendingHandler
            pendingHandler = nil
            handler?(isEmpty)
        }
        var timer: DispatchSourceTimer?
        if let deadline {
            timer = DispatchSource.makeTimerSource(queue: queue)
            timer?.setEventHandler { finish(false) }
            timer?.schedule(deadline: deadline)
            timer?.resume()
        }
        notify(queue: queue) {
            timer?.cancel()
            timer = nil
            finish(true)
        }
    }
}

private extension CLIResults {
    var trailingNewlinesTrimmed: CLIResults {
        var trimmed = self
        trimmed.output = String(output.trailingNewlineTrimmed)
        trimmed.error = String(error.trailingNewlineTrimmed)
        return trimmed
    }
}

/// Runs a command line tool synchronously, returns CLIResults
func runCLI(_ tool: String,
            arguments: [String] = [],
            environment: [String: String] = [:],
            stdIn: String = "") -> CLIResults
{
    let proc = ProcessRunner(tool, arguments: arguments, environment: environment, stdIn: stdIn)
    proc.run()
    return proc.results.trailingNewlinesTrimmed
}

/// Just like runCLI, but async
func runCliAsync(_ tool: String,
                 arguments: [String] = [],
                 environment: [String: String] = [:],
                 stdIn: String = "") async -> CLIResults
{
    let proc = ProcessRunner(tool, arguments: arguments, environment: environment, stdIn: stdIn)
    await proc.run()
    return proc.results.trailingNewlinesTrimmed
}

/// Just like runCLI, but async and with a timeout
/// throws ProcessError.timeout if the process times out
func runCliAsync(_ tool: String,
                 arguments: [String] = [],
                 environment: [String: String] = [:],
                 stdIn: String = "",
                 timeout: Int) async throws -> CLIResults
{
    let proc = ProcessRunner(tool, arguments: arguments, environment: environment, stdIn: stdIn)
    try await proc.run(timeout: timeout)
    return proc.results.trailingNewlinesTrimmed
}

/// like Python's subprocess.check_output
func checkOutput(_ tool: String,
                 arguments: [String] = [],
                 environment: [String: String] = [:],
                 stdIn: String = "") throws -> String
{
    let result = runCLI(
        tool,
        arguments: arguments,
        environment: environment,
        stdIn: stdIn
    )
    if result.exitcode != 0 {
        throw ProcessError.error(description: result.error)
    }
    return result.output
}
