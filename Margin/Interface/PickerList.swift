import AppKit

struct PickerRow {
    var symbol: String?
    var title: String
    var detail: String?
    var shortcut: String?
    /// Explains why the row can't be chosen. Such rows stay visible but are skipped by the arrow keys.
    var disabledReason: String?
    var run: @MainActor () -> Void
}

struct PickerSection {
    var title: String?
    var rows: [PickerRow]
}

/// A keyboard-driven list. It never takes focus, so the field or editor above it keeps the cursor.
final class PickerList: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private enum Item {
        case header(String)
        case row(PickerRow)
    }

    private let table = NSTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField.label("No results", color: Palette.muted)
    private var items: [Item] = []
    private var heightLimit: NSLayoutConstraint!
    var maximumHeight: CGFloat = 320 { didSet { updateHeight() } }
    var willRun: (() -> Void)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        table.addTableColumn(NSTableColumn(identifier: .init("row")))
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        scrollView.documentView = table
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        addSubview(emptyLabel)
        scrollView.pin(to: self)
        heightLimit = heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            heightLimit,
            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    func show(_ sections: [PickerSection]) {
        items = sections.flatMap { section in
            (section.title.map { [Item.header($0)] } ?? []) + section.rows.map(Item.row)
        }
        table.reloadData()
        emptyLabel.isHidden = !items.isEmpty
        updateHeight()
        let first = items.indices.first(where: isSelectable)
        table.selectRowIndexes(first.map { [$0] } ?? [], byExtendingSelection: false)
        if !items.isEmpty { table.scrollRowToVisible(0) }
    }

    private func updateHeight() {
        let total = items.indices.reduce(0) { $0 + tableView(table, heightOfRow: $1) }
        heightLimit.constant = min(items.isEmpty ? 44 : total, maximumHeight)
    }

    private func isSelectable(_ index: Int) -> Bool {
        if case .row(let row) = items[index] { return row.disabledReason == nil }
        return false
    }

    var selectedRow: PickerRow? {
        guard items.indices.contains(table.selectedRow), case .row(let row) = items[table.selectedRow] else { return nil }
        return row
    }

    func moveSelection(by step: Int) {
        let selectable = items.indices.filter(isSelectable)
        guard !selectable.isEmpty else { return }
        let current = selectable.firstIndex(of: table.selectedRow) ?? (step > 0 ? -1 : 0)
        let next = selectable[(current + step + selectable.count) % selectable.count]
        table.selectRowIndexes([next], byExtendingSelection: false)
        table.scrollRowToVisible(next)
        if let row = selectedRow {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: row.title, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
    }

    func runSelection() {
        guard let row = selectedRow, row.disabledReason == nil else { return }
        willRun?()
        row.run()
    }

    /// Handles list navigation for whichever view has the cursor.
    func handle(_ command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.moveDown): moveSelection(by: 1)
        case #selector(NSResponder.moveUp): moveSelection(by: -1)
        case #selector(NSResponder.insertNewline): runSelection()
        default: return false
        }
        return true
    }

    @objc private func clicked() {
        guard items.indices.contains(table.clickedRow), isSelectable(table.clickedRow) else { return }
        table.selectRowIndexes([table.clickedRow], byExtendingSelection: false)
        runSelection()
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = items[row] { return 24 }
        return 28
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { isSelectable(row) }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { TintedRowView() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        switch items[row] {
        case .header(let title):
            let label = NSTextField.label(title, size: 11, weight: .semibold, color: Palette.muted)
            return Self.cell([label], inset: 10)
        case .row(let row):
            return Self.cell(for: row)
        }
    }

    private static func cell(for row: PickerRow) -> NSView {
        let isEnabled = row.disabledReason == nil
        let color = isEnabled ? Palette.text : Palette.muted
        var views: [NSView] = []
        if let symbol = row.symbol {
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            icon.contentTintColor = Palette.muted
            icon.symbolConfiguration = .init(pointSize: 12, weight: .regular)
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            views.append(icon)
        }
        let title = NSTextField.label(row.title, size: 13, color: color)
        title.setContentCompressionResistancePriority(.init(400), for: .horizontal)
        views.append(title)
        if let detail = row.disabledReason ?? row.detail {
            views.append(NSTextField.label(detail, size: 11, color: Palette.muted))
        }
        views.append(NSStackView.spacer)
        if let shortcut = row.shortcut {
            let label = NSTextField.label(shortcut, size: 11, color: Palette.muted)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            views.append(label)
        }
        let cell = cell(views, inset: 10)
        cell.toolTip = row.disabledReason ?? row.detail
        cell.setAccessibilityLabel([row.title, row.disabledReason ?? row.detail].compactMap { $0 }.joined(separator: ", "))
        return cell
    }

    private static func cell(_ views: [NSView], inset: CGFloat) -> NSView {
        let cell = NSTableCellView()
        let stack = NSStackView.row(views)
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -inset),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

/// Draws the selection tint the same way whether or not the list has focus.
final class TintedRowView: NSTableRowView {
    override var isSelected: Bool { didSet { needsDisplay = true } }

    override func drawBackground(in dirtyRect: NSRect) {
        guard isSelected else { return }
        Palette.selection.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 5, yRadius: 5).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {}
}
