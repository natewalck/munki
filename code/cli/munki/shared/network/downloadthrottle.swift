//
//  downloadthrottle.swift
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

/// Keeps the combined rate of every download that shares it at or below a limit.
///
/// Each download reports the bytes it receives and is told how long to pause
/// before accepting more. Since all downloads draw on the same allowance, the
/// limit applies to their total and not to each one.
///
/// `@unchecked Sendable` because its lock guards everything that changes.
final class DownloadThrottle: @unchecked Sendable {
    /// The throttle set by the MaxDownloadKBytesPerSec preference, or nil if
    /// downloads are not limited. Read once per run.
    static let configured: DownloadThrottle? = {
        guard let limit = pref("MaxDownloadKBytesPerSec") else { return nil }
        guard let kBytesPerSecond = limit as? Int, kBytesPerSecond >= 0 else {
            DisplayAndLog.main.warning("Ignoring invalid MaxDownloadKBytesPerSec pref: \(limit)")
            return nil
        }
        let usedLimit = effectiveLimit(kBytesPerSecond)
        if usedLimit != kBytesPerSecond {
            DisplayAndLog.main.warning(
                "MaxDownloadKBytesPerSec of \(kBytesPerSecond) is too low for reliable downloads. Using \(usedLimit) instead."
            )
        }
        return DownloadThrottle(kBytesPerSecond: usedLimit)
    }()

    /// The lowest usable limit. macOS takes data from the network in pieces of
    /// up to 4 MB, and the connection is silent while we wait until the last
    /// piece is paid for. At this rate that is about 30 seconds. Slower than
    /// about half this rate, macOS gives up after its 60 seconds without
    /// progress, and many web servers have a similar limit.
    static let minimumKBytesPerSecond = 128

    /// Allow this much more time without progress when downloads are limited,
    /// since our own pauses count as time without progress
    static let additionalTimeout: TimeInterval = 60

    /// Raises limits that are too low to work. Zero still means unlimited.
    static func effectiveLimit(_ kBytesPerSecond: Int) -> Int {
        return kBytesPerSecond == 0 ? 0 : max(kBytesPerSecond, minimumKBytesPerSecond)
    }

    /// Unused allowance is kept for this long, so that a download that is
    /// briefly slower than the limit can catch up
    private static let maximumCredit: TimeInterval = 0.25

    private let bytesPerSecond: Double
    private let lock = NSLock()
    /// when the bytes received so far would have finished arriving at the limit
    private var paidUntil: TimeInterval = -.infinity

    /// Returns nil for a limit of zero, which means unlimited
    init?(kBytesPerSecond: Int) {
        guard kBytesPerSecond > 0 else { return nil }
        bytesPerSecond = Double(kBytesPerSecond) * 1024
    }

    /// How many downloads can share the limit with each still fast enough
    var maxConcurrentDownloads: Int {
        return max(1, Int(bytesPerSecond / 1024) / Self.minimumKBytesPerSecond)
    }

    /// Records received bytes. Returns the number of seconds the download that
    /// received them should pause. `now` is any clock that only moves forward.
    func pauseNeeded(afterReceiving byteCount: Int, now: TimeInterval) -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        paidUntil = max(paidUntil, now - Self.maximumCredit) + Double(byteCount) / bytesPerSecond
        return max(0, paidUntil - now)
    }
}
