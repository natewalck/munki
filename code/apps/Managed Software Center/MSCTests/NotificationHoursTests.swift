//
//  NotificationHoursTests.swift
//  MSCTests
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation
import Testing

struct NotificationHoursTests {
    @Test func hoursInRange() {
        #expect(NotificationHours(start: 0, end: 24).hours == Array(0 ..< 24))
        #expect(NotificationHours(start: 8, end: 11).hours == [8, 9, 10])
        #expect(NotificationHours(start: 22, end: 2).hours == [22, 23, 0, 1])
        #expect(NotificationHours(start: 22, end: 0).hours == [22, 23])
        #expect(NotificationHours(start: 9, end: 9).hours == Array(0 ..< 24))
        #expect(NotificationHours(start: -5, end: 99).hours == Array(0 ..< 24))
    }

    @Test func savedSelection() {
        let hours = NotificationHours(start: 22, end: 2)
        #expect(hours.selection(from: [1, 12, 23]) == [1, 23])
        #expect(hours.selection(from: []) == [22, 23, 0, 1])
        #expect(hours.selection(from: [12]) == [22, 23, 0, 1])
        #expect(hours.list([1, 23]) == [23, 1])
    }

    @Test func draggingSelectsOrDeselects() {
        let hours = NotificationHours(start: 22, end: 2)
        #expect(hours.selection([23], draggingFrom: 22, to: 0) == [22, 23, 0])
        #expect(hours.selection([23], draggingFrom: 1, to: 0) == [23, 0, 1])
        #expect(hours.selection([22, 23, 0], draggingFrom: 0, to: 23) == [22])
        // at least one hour stays selected
        #expect(hours.selection([22, 23], draggingFrom: 22, to: 1) == nil)
        #expect(hours.selection([22], draggingFrom: 22, to: 22) == nil)
    }

    @Test func labels() {
        let american = Locale(identifier: "en_US")
        let hours = NotificationHours(start: 9, end: 15)
        #expect(hours.hours.map { hours.label(for: $0, locale: american) } == ["9a", "10", "11", "12p", "1", "2"])
        let night = NotificationHours(start: 22, end: 2)
        #expect(night.hours.map { night.label(for: $0, locale: american) } == ["10p", "11", "12a", "1"])
        #expect(night.hours.map { night.label(for: $0, locale: Locale(identifier: "de_DE")) } == ["22", "23", "00", "01"])
    }

    @Test func spokenLabelsTellMorningFromAfternoon() {
        let hours = NotificationHours(start: 0, end: 24)
        let american = Set(hours.hours.map { hours.spokenLabel(for: $0, locale: Locale(identifier: "en_US")) })
        #expect(american.count == 24)
        #expect(hours.spokenLabel(for: 13, locale: Locale(identifier: "en_US")).hasSuffix("PM"))
        #expect(hours.spokenLabel(for: 13, locale: Locale(identifier: "de_DE")).hasPrefix("13"))
    }
}
