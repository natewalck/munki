//
//  NotificationHours.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import Foundation

/// The hours that a person can choose for update notifications, in the order they are shown
struct NotificationHours: Equatable {
    let hours: [Int]

    /// The end isn't included. The range can go past midnight.
    init(start: Int, end: Int) {
        let start = min(max(start, 0), 23)
        let end = min(max(end, 0), 24)
        if start == end {
            hours = Array(0 ..< 24)
        } else if start < end {
            hours = Array(start ..< end)
        } else {
            hours = Array(start ..< 24) + Array(0 ..< end)
        }
    }

    /// The hours to show as selected. That is all of them if none was chosen before.
    func selection(from savedHours: [Int]) -> Set<Int> {
        let selection = Set(savedHours).intersection(hours)
        return selection.isEmpty ? Set(hours) : selection
    }

    /// The selection as it's saved
    func list(_ selection: Set<Int>) -> [Int] {
        return hours.filter(selection.contains)
    }

    /// The selection after a click on one hour, or a drag from there to another. This selects
    /// or deselects all of them, depending on the first one. Returns nil if none would be left.
    func selection(_ selection: Set<Int>, draggingFrom first: Int, to last: Int) -> Set<Int>? {
        guard let firstIndex = hours.firstIndex(of: first), let lastIndex = hours.firstIndex(of: last)
        else { return nil }
        let dragged = hours[min(firstIndex, lastIndex) ... max(firstIndex, lastIndex)]
        if !selection.contains(first) {
            return selection.union(dragged)
        }
        let remaining = selection.subtracting(dragged)
        return remaining.isEmpty ? nil : remaining
    }

    /// Short labels such as "12a", "1", "2" or "00", "01", "02"
    func label(for hour: Int, locale: Locale = .current) -> String {
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "HH"
        let is12Hour = format.contains("a")
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = is12Hour ? "h" : "HH"
        guard let date = Calendar.current.date(from: DateComponents(hour: hour)) else { return "\(hour)" }
        let label = formatter.string(from: date)
        // only midnight, noon and the first hour say which half of the day it is
        guard is12Hour, hour % 12 == 0 || hour == hours.first else { return label }
        return label + (hour < 12 ? "a" : "p")
    }

    /// Labels that make sense on their own, such as "1 PM" or "13"
    func spokenLabel(for hour: Int, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("j")
        guard let date = Calendar.current.date(from: DateComponents(hour: hour)) else { return "\(hour)" }
        return formatter.string(from: date)
    }
}
