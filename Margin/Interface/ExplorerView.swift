import AppKit
import MarginCore

/// The folder tree. Nodes are cached by path, so a refresh keeps expansion and selection.
final class ExplorerView: FillView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private final class Node: NSObject {
        let path: VaultPath
        let isFolder: Bool

        init(path: VaultPath, isFolder: Bool) {
            self.path = path
            self.isFolder = isFolder
        }
    }

    private let outline = ExplorerOutline()
    private let nameLabel = NSTextField.label(size: 12, weight: .semibold)
    private var listing = VaultListing.empty
    private var nodes: [VaultPath: Node] = [:]
    private var isRefreshing = false

    var onOpen: ((VaultPath) -> Void)?
    var onExpansionChange: (() -> Void)?
    var onEscape: (() -> Void)? { didSet { outline.onEscape = onEscape } }

    init(commands: CommandRegistry, contextMenu: NSMenu) {
        super.init(fill: Palette.sidebar)
        let newNote = IconButton("square.and.pencil", label: "New Note") { commands.run(.newNote) }
        let newFolder = IconButton("folder.badge.plus", label: "New Folder") { commands.run(.newFolder) }
        let header = NSStackView.row([nameLabel, NSStackView.spacer, newNote, newFolder], spacing: 2)

        let column = NSTableColumn(identifier: .init("name"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.rowHeight = Metrics.row
        outline.indentationPerLevel = 12
        outline.intercellSpacing = .zero
        outline.backgroundColor = .clear
        outline.style = .plain
        outline.focusRingType = .none
        outline.selectionHighlightStyle = .none
        outline.autoresizesOutlineColumn = false
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.onReturn = { [weak self] in self?.activateSelection() }
        outline.menu = contextMenu
        outline.setAccessibilityLabel("Vault files")

        let scrollView = NSScrollView()
        scrollView.documentView = outline
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            header.topAnchor.constraint(equalTo: topAnchor),
            header.heightAnchor.constraint(equalToConstant: Metrics.navigation),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 2),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    var focusTarget: NSView { outline }

    /// Folder that a new note should go to: the selected folder, or the parent of the selected note.
    var selectedFolder: VaultPath? {
        guard let node = selectedNode else { return nil }
        return node.isFolder ? node.path : node.path.parent
    }

    private var selectedNode: Node? { outline.item(atRow: outline.selectedRow) as? Node }

    var expandedFolders: [VaultPath] {
        nodes.values.filter { $0.isFolder && outline.isItemExpanded($0) }.map(\.path).sorted { $0.string < $1.string }
    }

    func show(_ listing: VaultListing, vaultName: String) {
        let selected = selectedNode?.path
        self.listing = listing
        nameLabel.stringValue = vaultName
        let live = Set(listing.folders).union(listing.notes.lazy.map(\.path))
        nodes = nodes.filter { live.contains($0.key) }
        isRefreshing = true
        outline.reloadData()
        if let selected, let node = nodes[selected] { select(node) }
        isRefreshing = false
        needsLayout = true
    }

    func expand(_ folders: [VaultPath]) {
        isRefreshing = true
        for folder in folders.sorted(by: { $0.components.count < $1.components.count }) where listing.folders.contains(folder) {
            outline.expandItem(node(folder, isFolder: true))
        }
        isRefreshing = false
    }

    /// Selects a note and opens the folders above it.
    func reveal(_ path: VaultPath) {
        var parents: [VaultPath] = []
        var folder = path.parent
        while !folder.isRoot {
            parents.append(folder)
            folder = folder.parent
        }
        expand(parents)
        if let node = nodes[path] { select(node) }
    }

    private func select(_ node: Node) {
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        outline.selectRowIndexes([row], byExtendingSelection: false)
        outline.scrollRowToVisible(row)
    }

    func selectFirstRowIfNeeded() {
        if outline.selectedRow < 0, outline.numberOfRows > 0 { outline.selectRowIndexes([0], byExtendingSelection: false) }
    }

    @objc private func clicked() {
        guard outline.clickedRow >= 0 else { return }
        activateSelection()
    }

    private func activateSelection() {
        guard let node = selectedNode else { return }
        if !node.isFolder {
            onOpen?(node.path)
        } else if outline.isItemExpanded(node) {
            outline.collapseItem(node)
        } else {
            outline.expandItem(node)
        }
    }

    // MARK: Data

    private func node(_ path: VaultPath, isFolder: Bool) -> Node {
        if let node = nodes[path] { return node }
        let node = Node(path: path, isFolder: isFolder)
        nodes[path] = node
        return node
    }

    private func contents(of item: Any?) -> VaultListing.Folder {
        listing.contents(of: (item as? Node)?.path ?? .root)
    }

    func outlineView(_ view: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        let contents = contents(of: item)
        return contents.folders.count + contents.notes.count
    }

    func outlineView(_ view: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        let contents = contents(of: item)
        return index < contents.folders.count
            ? node(contents.folders[index], isFolder: true)
            : node(contents.notes[index - contents.folders.count], isFolder: false)
    }

    func outlineView(_ view: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? Node)?.isFolder ?? false }

    func outlineView(_ view: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { TintedRowView() }

    func outlineView(_ view: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("cell")
        let cell = view.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let label = NSTextField.label(size: 13)
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        cell.textField?.stringValue = node.isFolder ? node.path.name : node.path.title
        cell.textField?.textColor = Palette.text
        cell.toolTip = node.path.string
        cell.setAccessibilityLabel("\(node.isFolder ? "Folder" : "Note") \(node.path.string)")
        return cell
    }

    func outlineViewItemDidExpand(_ notification: Notification) { if !isRefreshing { onExpansionChange?() } }
    func outlineViewItemDidCollapse(_ notification: Notification) { if !isRefreshing { onExpansionChange?() } }
}

private final class ExplorerOutline: NSOutlineView {
    var onReturn: (() -> Void)?
    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "\r", "\u{3}": onReturn?()
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Right-clicking a row selects it first, so the menu always acts on the highlighted item.
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 { selectRowIndexes([row], byExtendingSelection: false) }
        return super.menu(for: event)
    }
}
