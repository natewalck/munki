//
//  downloadthrottleTests.swift
//  munkiCLItesting
//

import Foundation
import Testing

struct downloadThrottleTests {
    /// Zero means unlimited, so there is no throttle
    @Test func zeroOrNegativeLimitIsNoThrottle() {
        #expect(DownloadThrottle(kBytesPerSecond: 0) == nil)
        #expect(DownloadThrottle(kBytesPerSecond: -1) == nil)
    }

    /// Limits that would make downloads time out are raised
    @Test func veryLowLimitIsRaised() {
        #expect(DownloadThrottle.effectiveLimit(0) == 0)
        #expect(DownloadThrottle.effectiveLimit(1) == 128)
        #expect(DownloadThrottle.effectiveLimit(128) == 128)
        #expect(DownloadThrottle.effectiveLimit(2048) == 2048)
    }

    /// Two seconds' worth of data needs a pause of two seconds, less the 0.25 seconds of credit
    @Test func pausesUntilDataIsPaidFor() throws {
        let throttle = try #require(DownloadThrottle(kBytesPerSecond: 100))
        let pause = throttle.pauseNeeded(afterReceiving: 200 * 1024, now: 1000)
        #expect(abs(pause - 1.75) < 0.001)
    }

    /// Data received by several downloads counts towards one total
    @Test func pausesAddUpAcrossDownloads() throws {
        let throttle = try #require(DownloadThrottle(kBytesPerSecond: 100))
        _ = throttle.pauseNeeded(afterReceiving: 100 * 1024, now: 1000)
        let pause = throttle.pauseNeeded(afterReceiving: 100 * 1024, now: 1000)
        #expect(abs(pause - 1.75) < 0.001)
    }

    /// A long idle time must not allow a long burst afterwards
    @Test func idleTimeGivesLimitedCredit() throws {
        let throttle = try #require(DownloadThrottle(kBytesPerSecond: 100))
        _ = throttle.pauseNeeded(afterReceiving: 1024, now: 1000)
        let pause = throttle.pauseNeeded(afterReceiving: 100 * 1024, now: 5000)
        #expect(abs(pause - 0.75) < 0.001)
    }

    /// Data arriving slower than the limit is never held up
    @Test func slowDownloadIsNotPaused() throws {
        let throttle = try #require(DownloadThrottle(kBytesPerSecond: 100))
        for second in 0 ..< 10 {
            #expect(throttle.pauseNeeded(afterReceiving: 20 * 1024, now: Double(1000 + second)) == 0)
        }
    }
}
