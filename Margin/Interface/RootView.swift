import AppKit

/// Lays out header, navigation, explorer, editor and footer. Below the breakpoint the explorer slides over the
/// editor as a drawer. Above it, the explorer can stay pinned beside the editor.
final class RootView: NSView {
    let tabs: TabStrip
    let navigation: NavigationBar
    let status: StatusBar
    let explorer: ExplorerView
    let overlays = OverlayHost()
    private let editorArea = FillView(fill: Palette.editor)
    private let header = Divider()
    private let footer = Divider()
    private let splitter = SplitterView()
    private let drawerShade = DrawerShade()

    private var explorerWidthConstraint: NSLayoutConstraint!
    private var editorLeading: NSLayoutConstraint!
    private var isWide = false

    /// The user's choice for wide panels. A drawer is transient and isn't remembered.
    var isExplorerPinned = false
    private(set) var isDrawerOpen = false
    var explorerWidth: CGFloat = Metrics.drawerWidth
    var onLayoutChange: (() -> Void)?

    init(commands: CommandRegistry, contextMenu: NSMenu) {
        tabs = TabStrip { commands.run(.newTab) }
        navigation = NavigationBar(commands: commands)
        status = StatusBar(commands: commands)
        explorer = ExplorerView(commands: commands, contextMenu: contextMenu)
        super.init(frame: .zero)

        for view in [editorArea, navigation, drawerShade, explorer, splitter, tabs, header, status, footer, overlays] {
            addSubview(view)
        }
        explorerWidthConstraint = explorer.widthAnchor.constraint(equalToConstant: explorerWidth)
        editorLeading = editorArea.leadingAnchor.constraint(equalTo: leadingAnchor)
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabs.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.topAnchor.constraint(equalTo: tabs.bottomAnchor),
            navigation.leadingAnchor.constraint(equalTo: editorArea.leadingAnchor),
            navigation.trailingAnchor.constraint(equalTo: trailingAnchor),
            navigation.topAnchor.constraint(equalTo: header.bottomAnchor),
            editorLeading,
            editorArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            editorArea.topAnchor.constraint(equalTo: navigation.bottomAnchor),
            editorArea.bottomAnchor.constraint(equalTo: footer.topAnchor),
            explorer.leadingAnchor.constraint(equalTo: leadingAnchor),
            explorer.topAnchor.constraint(equalTo: header.bottomAnchor),
            explorer.bottomAnchor.constraint(equalTo: footer.topAnchor),
            explorerWidthConstraint,
            splitter.leadingAnchor.constraint(equalTo: explorer.trailingAnchor),
            splitter.topAnchor.constraint(equalTo: explorer.topAnchor),
            splitter.bottomAnchor.constraint(equalTo: explorer.bottomAnchor),
            drawerShade.leadingAnchor.constraint(equalTo: leadingAnchor),
            drawerShade.trailingAnchor.constraint(equalTo: trailingAnchor),
            drawerShade.topAnchor.constraint(equalTo: header.bottomAnchor),
            drawerShade.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: status.topAnchor),
            status.leadingAnchor.constraint(equalTo: leadingAnchor),
            status.trailingAnchor.constraint(equalTo: trailingAnchor),
            status.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        overlays.pin(to: self)
        splitter.onDrag = { [weak self] width in
            guard let self else { return }
            explorerWidth = width.clamped(to: Metrics.explorerWidths)
            arrange()
        }
        splitter.onDragEnd = { [weak self] in self?.onLayoutChange?() }
        drawerShade.onClick = { [weak self] in self?.closeDrawer() }
        arrange()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    var isExplorerVisible: Bool { isWide ? isExplorerPinned : isDrawerOpen }

    func toggleExplorer() {
        if isWide { isExplorerPinned.toggle() } else { isDrawerOpen.toggle() }
        arrange()
        onLayoutChange?()
    }

    func closeDrawer() {
        guard isDrawerOpen else { return }
        isDrawerOpen = false
        arrange()
        onLayoutChange?()
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        let wide = size.width >= Metrics.splitBreakpoint
        if wide != isWide {
            isWide = wide
            isDrawerOpen = false
            arrange()
            onLayoutChange?()
        }
    }

    func arrange() {
        let isVisible = isExplorerVisible
        explorer.isHidden = !isVisible
        splitter.isHidden = !isVisible
        splitter.isDraggable = isWide
        drawerShade.isHidden = !(isVisible && !isWide)
        explorerWidthConstraint.constant = isWide ? explorerWidth : Metrics.drawerWidth
        editorLeading.constant = isWide && isVisible ? explorerWidth + 1 : 0
        // A drawer covers text, so it must not let the editor shine through.
        explorer.fillOpacity = isWide ? backgroundOpacity : 1
    }

    var backgroundOpacity: CGFloat = 1 {
        didSet {
            for view in [tabs, navigation, status, editorArea] { view.fillOpacity = backgroundOpacity }
            arrange()
        }
    }

    func showContent(_ view: NSView) {
        guard view.superview !== editorArea else { return }
        editorArea.subviews.forEach { $0.removeFromSuperview() }
        editorArea.addSubview(view)
        view.pin(to: editorArea)
    }
}

private final class SplitterView: FillView {
    var onDrag: ((CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?
    var isDraggable = false { didSet { window?.invalidateCursorRects(for: self) } }

    init() {
        super.init(fill: Palette.divider)
        widthAnchor.constraint(equalToConstant: 1).isActive = true
    }

    // One point is hard to hit, so the grab area reaches past the line.
    override func hitTest(_ point: NSPoint) -> NSView? {
        !isHidden && isDraggable && frame.insetBy(dx: -4, dy: 0).contains(point) ? self : nil
    }

    override func resetCursorRects() {
        if isDraggable { addCursorRect(bounds.insetBy(dx: -4, dy: 0), cursor: .resizeLeftRight) }
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard let superview else { return }
        onDrag?(superview.convert(event.locationInWindow, from: nil).x)
    }

    override func mouseUp(with event: NSEvent) { onDragEnd?() }
}

/// Covers the editor while the drawer is open, so a click outside closes the drawer and does nothing else.
private final class DrawerShade: FillView {
    var onClick: (() -> Void)?

    init() { super.init(fill: .black.withAlphaComponent(0.25)) }

    override func mouseDown(with event: NSEvent) { onClick?() }
}
