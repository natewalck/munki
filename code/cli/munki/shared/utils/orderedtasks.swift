//
//  orderedtasks.swift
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

/// Runs `work` for every index in 0..<count, with at most `width` calls in progress at
/// once, and hands each result to `consume` in index order. Results that finish early
/// wait their turn, and new work isn't started while too many are waiting, so memory
/// use doesn't grow with `count`.
func forEachInOrder<Result: Sendable>(
    count: Int,
    width: Int,
    work: @escaping @Sendable (Int) async -> Result,
    consume: (Result) -> Void
) async {
    let width = max(width, 1)
    let maxUnconsumed = width * 8

    await withTaskGroup(of: (Int, Result).self) { group in
        var nextToStart = 0
        var nextToConsume = 0
        var running = 0
        var finished = [Int: Result]()

        func startWork() {
            while nextToStart < count,
                  running < width,
                  nextToStart - nextToConsume < maxUnconsumed
            {
                let index = nextToStart
                group.addTask { await (index, work(index)) }
                nextToStart += 1
                running += 1
            }
        }

        startWork()
        while let (index, result) = await group.next() {
            running -= 1
            finished[index] = result
            while let ready = finished.removeValue(forKey: nextToConsume) {
                consume(ready)
                nextToConsume += 1
            }
            startWork()
        }
    }
}
