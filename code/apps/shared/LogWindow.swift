//
//  LogWindow.swift
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import AppKit
import SwiftUI

/// The window that shows Munki's log, in Managed Software Center and MunkiStatus
final class LogWindowController: NSWindowController, NSWindowDelegate {
    private let log: LogViewModel

    init(logFile url: URL) {
        log = LogViewModel(url: url)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 658, height: 360),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.title = url.lastPathComponent
        window.contentView = NSHostingView(rootView: LogView(log: log))
        window.contentMinSize = LogView.minSize
        window.collectionBehavior = .fullScreenNone
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        if let screenFrame = NSScreen.main?.frame {
            window.setFrame(
                NSRect(x: 100, y: 200, width: screenFrame.width - 200, height: screenFrame.height - 300),
                display: false
            )
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        log.startWatching()
        super.showWindow(sender)
    }

    func windowWillClose(_: Notification) {
        log.stopWatching()
    }
}

final class LogViewModel: ObservableObject {
    @Published private(set) var visibleLines: [String] = []
    @Published var filter = "" {
        didSet { applyFilter() }
    }

    var url: URL { return file.url }

    private let file: LogFile
    private var timer: Timer?

    init(url: URL) {
        file = LogFile(url: url)
    }

    func startWatching() {
        guard timer == nil else { return }
        refresh()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            // timers fire on the thread of their run loop, here the main one
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .default)
        self.timer = timer
    }

    func stopWatching() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        if file.readNewLines() {
            applyFilter()
        }
    }

    private func applyFilter() {
        // NSString searches a long log many times faster than String
        visibleLines = filter.isEmpty ? file.lines : file.lines.filter {
            ($0 as NSString).range(of: filter, options: [.caseInsensitive, .diacriticInsensitive]).location != NSNotFound
        }
    }
}

private struct LogView: View {
    static let minSize = NSSize(width: 512, height: 360)

    @ObservedObject var log: LogViewModel

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 19) {
                PathControl(url: log.url)
                    .frame(maxWidth: .infinity)
                SearchField(text: $log.filter)
                    .frame(width: 200)
            }
            .frame(height: 22)
            .padding(.leading, 4)
            .padding(.trailing, 11)
            LogTable(lines: log.visibleLines, filter: log.filter)
        }
        .padding(.top, 6)
        // the hosting view sets the minimum size of the window from this
        .frame(minWidth: Self.minSize.width, minHeight: Self.minSize.height)
    }
}

// SwiftUI has nothing like these controls on macOS 12.

private struct PathControl: NSViewRepresentable {
    let url: URL

    func makeNSView(context _: Context) -> NSPathControl {
        let control = NSPathControl()
        control.isEditable = false
        control.refusesFirstResponder = true
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateNSView(_ control: NSPathControl, context _: Context) {
        if control.url != url {
            control.url = url
        }
    }
}

private struct SearchField: NSViewRepresentable {
    @Binding var text: String

    final class Coordinator: NSObject {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        @objc func searchFieldChanged(_ sender: NSSearchField) {
            text.wrappedValue = sender.stringValue
        }
    }

    func makeCoordinator() -> Coordinator {
        return Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.focusRingType = .none
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchFieldChanged(_:))
        return field
    }

    func updateNSView(_: NSSearchField, context: Context) {
        context.coordinator.text = $text
    }
}

/// A log can have very many lines, so this only makes views for the lines that are in view.
private struct LogTable: NSViewRepresentable {
    let lines: [String]
    let filter: String

    func makeCoordinator() -> LogTableDataSource {
        return LogTableDataSource()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let table = LogTableView()
        table.addTableColumn(NSTableColumn(identifier: LogTableDataSource.cellIdentifier))
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.intercellSpacing = .zero
        table.rowHeight = 18
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsTypeSelect = false
        table.focusRingType = .none
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.setDraggingSourceOperationMask(.every, forLocal: false)

        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let table = scrollView.documentView as? NSTableView,
              context.coordinator.lines != lines
        else { return }
        let oldLines = context.coordinator.lines
        let hasSameFilter = context.coordinator.filter == filter
        context.coordinator.lines = lines
        context.coordinator.filter = filter
        if hasSameFilter {
            // New lines are always added at the end, also when the log is replaced. So the other
            // rows and the selection can stay, but the last line may have become longer.
            table.noteNumberOfRowsChanged()
            let lastRow = oldLines.count - 1
            if lines.indices.contains(lastRow), lines[lastRow] != oldLines[lastRow] {
                table.reloadData(forRowIndexes: [lastRow], columnIndexes: [0])
            }
        } else {
            table.deselectAll(nil)
            table.reloadData()
        }
        if !lines.isEmpty {
            table.scrollRowToVisible(lines.count - 1)
        }
    }
}

private final class LogTableView: NSTableView {
    @objc func copy(_: Any?) {
        guard let source = dataSource as? LogTableDataSource else { return }
        NSPasteboard.general.clearContents()
        source.write(selectedRowIndexes, to: .general)
    }
}

private final class LogTableDataSource: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    static let cellIdentifier = NSUserInterfaceItemIdentifier("line")

    var lines: [String] = []
    var filter = ""

    func write(_ rows: IndexSet, to pasteboard: NSPasteboard) {
        let text = rows.map { lines[$0] + "\n" }.joined()
        pasteboard.writeObjects([text as NSString])
    }

    func numberOfRows(in _: NSTableView) -> Int {
        return lines.count
    }

    func tableView(_ tableView: NSTableView, viewFor _: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: Self.cellIdentifier, owner: nil) as? NSTableCellView
            ?? makeCell()
        cell.textField?.stringValue = lines[row]
        return cell
    }

    private func makeCell() -> NSTableCellView {
        let textField = NSTextField(labelWithString: "")
        textField.font = NSFont(name: "Menlo-Regular", size: 11)
        textField.lineBreakMode = .byClipping
        textField.allowsExpansionToolTips = true
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let cell = NSTableCellView()
        cell.identifier = Self.cellIdentifier
        cell.addSubview(textField)
        cell.textField = textField
        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    /// Lets people drag lines to other apps, as one text
    func tableView(_: NSTableView, writeRowsWith rowIndexes: IndexSet, to pasteboard: NSPasteboard) -> Bool {
        write(rowIndexes, to: pasteboard)
        return true
    }
}
