//
//  orderedtasksTests.swift
//  munki
//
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
import Testing

private actor Counter {
    private(set) var current = 0
    private(set) var highest = 0

    func start() {
        current += 1
        highest = max(highest, current)
    }

    func finish() {
        current -= 1
    }
}

struct orderedTasksTests {
    @Test(arguments: [0, 1, 5, 200], [0, 1, 8])
    func resultsArriveInOrder(count: Int, width: Int) async {
        var results = [Int]()
        await forEachInOrder(count: count, width: width) { index in
            // earlier items take longer
            try? await Task.sleep(nanoseconds: UInt64((count - index) % 7) * 100_000)
            return index * 2
        } consume: { results.append($0) }
        #expect(results == (0 ..< count).map { $0 * 2 })
    }

    /// Repo plugins depend on this
    @Test func widthOfOneNeverOverlaps() async {
        let counter = Counter()
        await forEachInOrder(count: 50, width: 1) { _ in
            await counter.start()
            await Task.yield()
            await counter.finish()
        } consume: { _ in }
        #expect(await counter.highest == 1)
    }

    @Test func neverRunsMoreThanWidth() async {
        let counter = Counter()
        await forEachInOrder(count: 100, width: 4) { _ in
            await counter.start()
            try? await Task.sleep(nanoseconds: 100_000)
            await counter.finish()
        } consume: { _ in }
        #expect(await counter.highest <= 4)
    }
}
