//
//  HoursSelector.swift
//  Managed Software Center
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import SwiftUI

/// A row of hours. A click selects or deselects an hour, and a drag does that for several.
struct HoursSelector: View {
    let hours: NotificationHours
    @Binding var selection: Set<Int>

    /// Where a drag began, and what was selected then
    @State private var drag: (hour: Int, selection: Set<Int>)?
    /// The hour that the arrow keys and Space work on
    @State private var focusedHour: Int?
    @FocusState private var hasFocus: Bool

    private let cornerRadius: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            let cellWidth = geometry.size.width / CGFloat(hours.hours.count)
            ZStack(alignment: .leading) {
                background
                selectedCells(width: cellWidth)
                cells(width: cellWidth)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(in: geometry.size))
        }
        .background(spaceKeyButton)
        .focusableWithoutRing()
        .focused($hasFocus)
        .onMoveCommand(perform: moveFocus)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: MSCLocalizedString(
            "Hours", comment: "Accessibility label for hour selector"
        )))
        .accessibilityHint(Text(verbatim: MSCLocalizedString(
            "Use arrow keys to navigate hours, space to toggle selection",
            comment: "Accessibility help for hour selector"
        )))
    }

    private var background: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Color(NSColor.controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(Color(NSColor.gridColor), lineWidth: 0.75)
            )
    }

    /// Hours next to each other look like one shape.
    private func selectedCells(width: CGFloat) -> some View {
        ForEach(selectedRanges, id: \.lowerBound) { range in
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(Color.accentColor)
                .frame(width: width * CGFloat(range.count) - 2)
                .padding(.vertical, 1)
                .offset(x: width * CGFloat(range.lowerBound) + 1)
        }
    }

    private var selectedRanges: [Range<Int>] {
        let indices = hours.hours.indices.filter { selection.contains(hours.hours[$0]) }
        return IndexSet(indices).rangeView.map { $0 }
    }

    private func cells(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(hours.hours, id: \.self) { hour in
                cell(hour)
                    .frame(width: width, alignment: .leading)
            }
        }
    }

    private func cell(_ hour: Int) -> some View {
        let isSelected = selection.contains(hour)
        return Text(verbatim: hours.label(for: hour))
            .font(.system(size: hours.hours.count > 12 ? 11 : 13))
            .foregroundColor(Color(isSelected ? NSColor.alternateSelectedControlTextColor : NSColor.controlTextColor))
            .fixedSize()
            .padding(.leading, cornerRadius - 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if hour != hours.hours.first, !isSelected {
                    Rectangle()
                        .fill(Color(NSColor.gridColor))
                        .frame(width: 0.75)
                }
            }
            .overlay {
                if hasFocus, hour == (focusedHour ?? hours.hours.first) {
                    RoundedRectangle(cornerRadius: cornerRadius - 1)
                        .strokeBorder(Color(NSColor.keyboardFocusIndicatorColor), lineWidth: 3)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: hours.spokenLabel(for: hour)))
            .accessibilityIdentifier("settings.hour.\(hour)")
            .accessibilityHint(Text(verbatim: MSCLocalizedString(
                "Press to toggle hour selection", comment: "Accessibility help for hour cell"
            )))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { toggle(hour) }
    }

    // MARK: Mouse

    private func dragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                // a drag can go a little above or below
                guard value.location.y >= -8, value.location.y <= size.height + 8 else { return }
                let hour = self.hour(at: value.location.x, width: size.width)
                let start = drag ?? (hour, selection)
                if drag == nil {
                    drag = start
                    hasFocus = true
                }
                focusedHour = hour
                select(from: start.hour, to: hour, startingWith: start.selection)
            }
            .onEnded { _ in drag = nil }
    }

    private func hour(at x: CGFloat, width: CGFloat) -> Int {
        let index = Int(x / width * CGFloat(hours.hours.count))
        return hours.hours[min(max(index, 0), hours.hours.count - 1)]
    }

    // MARK: Keyboard

    private func moveFocus(_ direction: MoveCommandDirection) {
        let index = hours.hours.firstIndex { $0 == focusedHour } ?? 0
        switch direction {
        case .left where index > 0: focusedHour = hours.hours[index - 1]
        case .right where index < hours.hours.count - 1: focusedHour = hours.hours[index + 1]
        default: break
        }
    }

    /// SwiftUI has no other way to get the Space key before macOS 14.
    private var spaceKeyButton: some View {
        Button("") { toggle(focusedHour ?? hours.hours[0]) }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!hasFocus)
            .opacity(0)
            .accessibilityHidden(true)
    }

    private func toggle(_ hour: Int) {
        select(from: hour, to: hour, startingWith: selection)
    }

    private func select(from first: Int, to last: Int, startingWith oldSelection: Set<Int>) {
        if let newSelection = hours.selection(oldSelection, draggingFrom: first, to: last),
           newSelection != selection
        {
            selection = newSelection
        }
    }
}

private extension View {
    /// The focused hour has a ring of its own.
    @ViewBuilder func focusableWithoutRing() -> some View {
        if #available(macOS 14, *) {
            focusable(interactions: .edit).focusEffectDisabled()
        } else {
            focusable()
        }
    }
}
