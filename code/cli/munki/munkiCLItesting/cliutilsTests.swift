//
//  cliutilsTests.swift
//  munkiCLItesting
//
//  Created by Greg Neagle on 12/24/25.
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

import Testing

struct runCLITests {
    /// Basic tests for runCLI functionality
    @Test func outputIsExpected() {
        let expectedOutput = "Hello, world"
        let results = runCLI("/bin/echo", arguments: [expectedOutput])
        #expect(results.exitcode == 0)
        #expect(results.output == expectedOutput)
    }

    @Test func returnsErrorForNonExistentTool() {
        let results = runCLI("/bin/_does_not_exist")
        #expect(results.exitcode != 0)
    }

    @Test func returnsErrorWhenExpected() {
        let results = runCLI("/usr/bin/false")
        #expect(results.exitcode == 1)
    }
}

struct runCliAsyncTests {
    /// Basic tests for runCliAsync functionality
    @Test func outputIsExpected() async {
        let expectedOutput = "Hello, world"
        let results = await runCliAsync("/bin/echo", arguments: [expectedOutput])
        #expect(results.exitcode == 0)
        #expect(results.output == expectedOutput)
    }

    @Test func returnsErrorForNonExistentTool() async {
        let results = await runCliAsync("/bin/_does_not_exist")
        #expect(results.exitcode != 0)
    }

    @Test func returnsErrorWhenExpected() async {
        let results = await runCliAsync("/usr/bin/false")
        #expect(results.exitcode == 1)
    }

    @Test func throwsExceptionForTimeout() async throws {
        await #expect(throws: ProcessError.self) {
            _ = try await runCliAsync("/bin/sleep", arguments: ["2"], timeout: 1)
        }
    }

    @Test func doesNotThrowExceptionForTimeout() async throws {
        _ = try await runCliAsync("/bin/sleep", arguments: ["1"], timeout: 2)
    }
}

struct checkOutputTests {
    /// Basic tests for checkOutput functionality
    @Test func outputIsExpected() throws {
        let expectedOutput = "Hello, world"
        let toolOutput = try checkOutput("/bin/echo", arguments: [expectedOutput])
        #expect(toolOutput == expectedOutput)
    }

    @Test func throwsExceptionForNonExistentTool() throws {
        #expect(throws: ProcessError.self) {
            try checkOutput("/bin/_does_not_exist")
        }
    }

    @Test func throwsExceptionForToolError() throws {
        #expect(throws: ProcessError.self) {
            try checkOutput("/usr/bin/false")
        }
    }
}

/// These check that we never return before everything the process wrote has been read.
/// A process that has exited can still have output waiting in its pipes.
struct outputCompletenessTests {
    /// writes 600,000 bytes to stdout and 400,000 to stderr, then exits immediately
    let bigOutputScript = "head -c 600000 /dev/zero | tr '\\0' 'o'; head -c 400000 /dev/zero | tr '\\0' 'e' >&2"
    /// exits right away, but leaves a background process holding stdout and stderr open for 3 seconds
    let lingeringChildScript = "echo first; (sleep 3; echo late) & echo second"

    /// exits right away, but a background process writes more output 0.4 seconds later,
    /// which is within the time we're willing to wait for the pipes to close
    let lateWriterScript = "echo first; (sleep 0.4; echo late) & echo second"

    @Test func runCLIWaitsForOutputWrittenAfterTheProcessExits() {
        let results = runCLI("/bin/sh", arguments: ["-c", lateWriterScript])
        #expect(results.output.contains("first"))
        #expect(results.output.contains("second"))
        #expect(results.output.contains("late"))
        #expect(results.outputComplete)
    }

    @Test func runCliAsyncWaitsForOutputWrittenAfterTheProcessExits() async {
        let results = await runCliAsync("/bin/sh", arguments: ["-c", lateWriterScript])
        #expect(results.output.contains("late"))
        #expect(results.outputComplete)
    }

    @Test func runCliAsyncWithTimeoutWaitsForOutputWrittenAfterTheProcessExits() async throws {
        let results = try await runCliAsync("/bin/sh", arguments: ["-c", lateWriterScript], timeout: 30)
        #expect(results.output.contains("late"))
        #expect(results.outputComplete)
    }

    @Test func resultsAreCompleteByDefault() {
        #expect(CLIResults().outputComplete)
    }

    @Test func runCLIKeepsAllOfLargeOutputOnBothStreams() {
        for _ in 0 ..< 40 {
            let results = runCLI("/bin/sh", arguments: ["-c", bigOutputScript])
            #expect(results.output.utf8.count == 600_000)
            #expect(results.error.utf8.count == 400_000)
            #expect(results.outputComplete)
            #expect(results.exitcode == 0)
        }
    }

    @Test func runCliAsyncKeepsAllOfLargeOutputOnBothStreams() async {
        for _ in 0 ..< 40 {
            let results = await runCliAsync("/bin/sh", arguments: ["-c", bigOutputScript])
            #expect(results.output.utf8.count == 600_000)
            #expect(results.error.utf8.count == 400_000)
            #expect(results.outputComplete)
            #expect(results.exitcode == 0)
        }
    }

    @Test func runCliAsyncWithTimeoutKeepsAllOfLargeOutputOnBothStreams() async throws {
        for _ in 0 ..< 40 {
            let results = try await runCliAsync("/bin/sh", arguments: ["-c", bigOutputScript], timeout: 30)
            #expect(results.output.utf8.count == 600_000)
            #expect(results.error.utf8.count == 400_000)
            #expect(results.outputComplete)
        }
    }

    @Test func runCLIFlagsOutputAsIncompleteWhenABackgroundProcessKeepsThePipesOpen() {
        let results = runCLI("/bin/sh", arguments: ["-c", lingeringChildScript])
        #expect(results.exitcode == 0)
        #expect(results.output.contains("first"))
        #expect(results.output.contains("second"))
        #expect(!results.output.contains("late"))
        #expect(!results.outputComplete)
    }

    @Test func runCliAsyncFlagsOutputAsIncompleteWhenABackgroundProcessKeepsThePipesOpen() async {
        let results = await runCliAsync("/bin/sh", arguments: ["-c", lingeringChildScript])
        #expect(results.exitcode == 0)
        #expect(results.output.contains("first"))
        #expect(!results.output.contains("late"))
        #expect(!results.outputComplete)
    }

    @Test func runCliAsyncWithTimeoutFlagsOutputAsIncompleteWhenABackgroundProcessKeepsThePipesOpen() async throws {
        let results = try await runCliAsync("/bin/sh", arguments: ["-c", lingeringChildScript], timeout: 30)
        #expect(results.exitcode == 0)
        #expect(!results.outputComplete)
    }

    @Test func ordinaryCommandsAreFlaggedComplete() async {
        #expect(runCLI("/bin/echo", arguments: ["hello"]).outputComplete)
        #expect(await runCliAsync("/bin/echo", arguments: ["hello"]).outputComplete)
    }
}

/// These check input, cancelling and waiting
struct ProcessRunnerTests {
    @Test func stdInReachesTheProcess() async {
        #expect(runCLI("/bin/cat", stdIn: "hello").output == "hello")
        #expect(await runCliAsync("/bin/cat", stdIn: "hello").output == "hello")
    }

    @Test func emptyStdInIsClosed() {
        // cat would never exit if its stdin stayed open
        let results = runCLI("/bin/cat")
        #expect(results.exitcode == 0)
        #expect(results.output.isEmpty)
    }

    @Test func stdInCanBeLargerThanAPipeHolds() {
        let input = String(repeating: "x", count: 1_000_000)
        #expect(runCLI("/bin/cat", stdIn: input).output == input)
    }

    @Test func processCanExitWithoutReadingItsStdIn() {
        let input = String(repeating: "x", count: 1_000_000)
        #expect(runCLI("/bin/sh", arguments: ["-c", "exit 3"], stdIn: input).exitcode == 3)
    }

    @Test func environmentReplacesOurs() {
        let results = runCLI("/usr/bin/env", environment: ["MUNKI_TEST": "yes"])
        #expect(results.output == "MUNKI_TEST=yes")
    }

    @Test func charactersSplitAcrossWritesAreKept() {
        // the two bytes of an e with an acute accent, written separately
        let results = runCLI("/bin/sh", arguments: ["-c", "printf 'caf\\303'; sleep 0.2; printf '\\251'"])
        #expect(results.output == "café")
    }

    @Test func onlyTrailingNewlinesAreTrimmed() {
        let results = runCLI("/bin/sh", arguments: ["-c", "echo; echo ' a'; echo 'b '; echo c >&2"])
        #expect(results.output == "\n a\nb ")
        #expect(results.error == "c")
    }

    @Test func failureToStartIsReported() async {
        let proc = ProcessRunner("/bin/_does_not_exist")
        await proc.run()
        #expect(proc.results.exitcode == -1)
        #expect(proc.results.failureDetail.contains("/bin/_does_not_exist"))
    }

    @Test func cancelStopsTheProcess() async throws {
        // (unsafe) because results has a lock, and cancel() is meant for use while the process runs
        nonisolated(unsafe) let proc = ProcessRunner("/bin/sh", arguments: ["-c", "echo ready; exec sleep 30"])
        async let finished: Void = proc.run()
        // cancelling does nothing until the process is running
        while proc.results.output.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let cancelled = Date()
        proc.cancel()
        await finished
        #expect(Date().timeIntervalSince(cancelled) < 20)
        #expect(proc.results.exitcode == Int(SIGTERM))
        #expect(!proc.results.timedOut)
    }

    @Test func timeoutStopsTheProcessAndIsRecorded() async throws {
        let marker = try #require(tempFile(), "Can't get a temp file path")
        let proc = ProcessRunner("/bin/sh", arguments: ["-c", "trap 'echo stopped > \"\(marker)\"; exit 0' TERM; while :; do sleep 0.1; done"])
        await #expect(throws: ProcessError.self) {
            try await proc.run(timeout: 1)
        }
        #expect(proc.results.timedOut)
        #expect(proc.results.exitcode == Int.max)
        // the process was sent SIGTERM, so its trap runs
        for _ in 0 ..< 100 where !FileManager.default.fileExists(atPath: marker) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        #expect(FileManager.default.fileExists(atPath: marker))
    }

    @Test func zeroTimeoutMeansNoLimit() async throws {
        let results = try await runCliAsync("/bin/echo", arguments: ["hello"], timeout: 0)
        #expect(results.output == "hello")
    }

    /// A process we stopped waiting for must still be able to write its output
    @Test func lateOutputIsStillReadAfterWeReturn() async throws {
        let marker = try #require(tempFile(), "Can't get a temp file path")
        // writes more than a pipe can hold after we've returned, then creates the marker
        let script = "(sleep 2; head -c 300000 /dev/zero && touch \"\(marker)\") & echo first"
        let results = runCLI("/bin/sh", arguments: ["-c", script])
        #expect(results.output == "first")
        #expect(!results.outputComplete)
        for _ in 0 ..< 100 where !FileManager.default.fileExists(atPath: marker) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        #expect(FileManager.default.fileExists(atPath: marker))
    }

    @Test func manyCanRunAtOnce() async {
        await withTaskGroup(of: String.self) { group in
            for index in 0 ..< 100 {
                group.addTask {
                    await runCliAsync("/bin/sh", arguments: ["-c", "sleep 0.2; echo \(index)"]).output
                }
            }
            var outputs = Set<String>()
            for await output in group {
                outputs.insert(output)
            }
            #expect(outputs.count == 100)
        }
    }
}
