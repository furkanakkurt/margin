import AppKit

/// A search field above a list: Actions, the quick switcher and the folder picker.
final class PickerLayer: OverlayCard, OverlayLayer {
    enum Placement {
        /// Grows upward from the Actions button in the footer.
        case actions
        /// Hangs below the header.
        case top
    }

    private let input: InputField
    private let list = PickerList()
    private let placement: Placement
    private let load: (String, @escaping ([PickerSection]) -> Void) -> Void
    private var generation = 0
    /// Commands with a shortcut that opens this layer close it again when pressed twice.
    let opener: CommandID?

    var isForm: Bool { false }
    var initialFocus: NSView? { input.field }

    /// `load` may answer later. Answers to a query that has since changed are dropped.
    init(
        placeholder: String, placement: Placement, opener: CommandID? = nil,
        load: @escaping (String, @escaping ([PickerSection]) -> Void) -> Void
    ) {
        input = InputField(placeholder: placeholder)
        self.placement = placement
        self.opener = opener
        self.load = load
        super.init()
        let column = NSStackView.column([input, list], spacing: 6)
        addSubview(column)
        column.pin(to: self, inset: 8)
        input.onChange = { [weak self] _ in self?.refresh() }
        input.onCommand = { [weak self] in self?.list.handle($0) ?? false }
        list.willRun = { [weak self] in self?.dismiss() }
        setAccessibilityRole(.group)
        setAccessibilityLabel(placeholder)
        refresh()
    }

    private func refresh() {
        generation += 1
        let requested = generation
        load(input.text) { [weak self] sections in
            guard let self, requested == generation else { return }
            list.show(sections)
        }
    }

    private func dismiss() { (superview as? OverlayHost)?.dismiss(self) }

    override func layout() {
        super.layout()
        guard let host = superview else { return }
        let chrome: CGFloat = 28 + 6 + 16
        let available = placement == .actions
            ? host.bounds.height * 0.7
            : host.bounds.height - Metrics.tabStrip - Metrics.footer - 24
        list.maximumHeight = max(60, min(available - chrome, placement == .top ? 360 : .infinity))
    }

    func place(in host: NSView) -> [NSLayoutConstraint] {
        switch placement {
        case .actions:
            [
                widthAnchor.constraint(equalToConstant: min(330, host.bounds.width - 16)),
                trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -8),
                bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -Metrics.footer - 6),
            ]
        case .top:
            [
                widthAnchor.constraint(equalToConstant: min(460, host.bounds.width - 24)),
                centerXAnchor.constraint(equalTo: host.centerXAnchor),
                topAnchor.constraint(equalTo: host.topAnchor, constant: Metrics.tabStrip + 10),
            ]
        }
    }
}

/// Link suggestions next to the caret. The editor keeps focus and forwards the arrow keys.
final class CompletionPopup: OverlayCard {
    let list = PickerList()

    override init() {
        super.init()
        list.maximumHeight = 168
        addSubview(list)
        list.pin(to: self, inset: 4)
    }

    private var position: [NSLayoutConstraint] = []

    func show(_ rows: [PickerRow], near caret: NSRect, in host: NSView) {
        if superview !== host { host.addSubview(self) }
        list.show([PickerSection(title: nil, rows: rows)])
        layoutSubtreeIfNeeded()
        let width = min(280, host.bounds.width - 16)
        let height = fittingSize.height
        let x = min(max(8, caret.minX - 10), host.bounds.width - width - 8)
        let below = caret.minY - 4 - height
        let y = below > Metrics.footer ? below : caret.maxY + 4
        NSLayoutConstraint.deactivate(position)
        position = [
            widthAnchor.constraint(equalToConstant: width),
            leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: x),
            bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -y),
        ]
        NSLayoutConstraint.activate(position)
    }
}
