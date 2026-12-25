import AppKit
import MarginCore

struct TabItem: Equatable {
    enum Badge: Equatable { case none, dirty, problem }

    var path: VaultPath
    var badge: Badge
    var isActive: Bool
}

/// The draggable header with one tab per open note.
final class TabStrip: FillView {
    private let row = NSStackView.row([], spacing: 2)
    private let scrollView = NSScrollView()
    private var tabs: [TabView] = []
    var onSelect: ((VaultPath) -> Void)?
    var onClose: ((VaultPath) -> Void)?

    init(onNewTab: @escaping () -> Void) {
        super.init(fill: Palette.sidebar)
        let plus = IconButton("plus", label: "New Tab (⌘T)", onClick: onNewTab)
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(row)
        scrollView.documentView = document
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        // The strip lies under the title bar, which would otherwise push its contents down.
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        addSubview(plus)
        // The strip is only as wide as its tabs, so the rest of the header stays free for dragging the panel.
        let hugging = scrollView.widthAnchor.constraint(equalTo: row.widthAnchor)
        hugging.priority = .defaultLow
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Metrics.tabStrip),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.trafficLights),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            hugging,
            plus.leadingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: 4),
            plus.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            plus.centerYAnchor.constraint(equalTo: centerYAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.heightAnchor.constraint(equalTo: scrollView.heightAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: row.widthAnchor),
            row.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            row.topAnchor.constraint(equalTo: document.topAnchor),
            row.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
    }

    func show(_ items: [TabItem]) {
        while tabs.count > items.count { tabs.removeLast().removeFromSuperview() }
        while tabs.count < items.count {
            let tab = TabView()
            tab.onSelect = { [weak self] in self?.onSelect?($0) }
            tab.onClose = { [weak self] in self?.onClose?($0) }
            tabs.append(tab)
            row.addArrangedSubview(tab)
        }
        for (tab, item) in zip(tabs, items) { tab.show(item) }
        layoutSubtreeIfNeeded()
        if let active = tabs.first(where: { $0.item?.isActive == true }) { active.scrollToVisible(active.bounds) }
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class TabView: FillView {
    private let title = NSTextField.label(size: 12)
    private let badge = NSImageView()
    private lazy var close = IconButton("xmark", label: "Close Tab", size: 9) { [weak self] in
        guard let self, let item else { return }
        onClose?(item.path)
    }
    private(set) var item: TabItem?
    var onSelect: ((VaultPath) -> Void)?
    var onClose: ((VaultPath) -> Void)?

    init() {
        super.init()
        cornerRadius = 6
        badge.symbolConfiguration = .init(pointSize: 8, weight: .bold)
        let content = NSStackView.row([badge, title, close], spacing: 5)
        content.detachesHiddenViews = true
        addSubview(content)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
            title.widthAnchor.constraint(lessThanOrEqualToConstant: 150),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilitySubrole(.tabButtonSubrole)
    }

    func show(_ item: TabItem) {
        guard item != self.item else { return }
        self.item = item
        title.stringValue = item.path.title
        title.textColor = item.isActive ? Palette.text : Palette.muted
        title.font = .systemFont(ofSize: 12, weight: item.isActive ? .medium : .regular)
        fill = item.isActive ? Palette.editor : nil
        border = item.isActive ? Palette.divider : nil
        let state: String
        switch item.badge {
        case .none:
            state = ""
        case .dirty:
            badge.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "Unsaved")
            badge.contentTintColor = Palette.accent
            state = ", unsaved"
        case .problem:
            badge.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Needs attention")
            badge.contentTintColor = Palette.warning
            state = ", needs attention"
        }
        badge.isHidden = item.badge == .none
        toolTip = item.path.string
        setAccessibilityLabel(item.path.title + state)
        setAccessibilityValue(item.isActive)
    }

    override func mouseDown(with event: NSEvent) {
        if let item { onSelect?(item.path) }
    }

    override func otherMouseUp(with event: NSEvent) {
        if let item { onClose?(item.path) }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let item else { return false }
        onSelect?(item.path)
        return true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
