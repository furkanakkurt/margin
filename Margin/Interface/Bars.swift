import AppKit
import MarginCore

/// Sidebar toggle, folder breadcrumb, search and the Actions menu button.
final class NavigationBar: FillView {
    private let breadcrumb = NSTextField.label(size: 12, color: Palette.muted)
    private let sidebar: IconButton

    init(commands: CommandRegistry) {
        sidebar = IconButton("sidebar.left", label: "Toggle Explorer (⌥⌘S)") { commands.run(.toggleExplorer) }
        super.init(fill: Palette.editor)
        let search = IconButton("magnifyingglass", label: "Open Note (⌘O)") { commands.run(.quickSwitcher) }
        let more = IconButton("ellipsis", label: "Actions (⌘K)") { commands.run(.showActions) }
        breadcrumb.lineBreakMode = .byTruncatingHead
        breadcrumb.alignment = .center
        breadcrumb.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        breadcrumb.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView.row([sidebar, breadcrumb, search, more], spacing: 4)
        addSubview(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Metrics.navigation),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func show(path: VaultPath?, isExplorerOpen: Bool) {
        breadcrumb.stringValue = path?.parent.components.joined(separator: " / ") ?? ""
        breadcrumb.toolTip = path?.string
        breadcrumb.setAccessibilityLabel(path.map { "Path: \($0.string)" } ?? "No note open")
        sidebar.isOn = isExplorerOpen
    }
}

/// Save state on the left with a way out of any problem, and the Actions button on the right.
final class StatusBar: FillView {
    struct Status: Equatable {
        enum Tone { case normal, warning, error }

        var text: String
        var tone: Tone = .normal
        var recovery: CommandID?
    }

    private let label = NSTextField.label("", size: 11, color: Palette.muted)
    private var recoveryButton: LinkButton!
    let actionsButton: NSView
    private var recovery: CommandID?

    init(commands: CommandRegistry) {
        let actions = LinkButton("Actions  ⌘K") { commands.run(.showActions) }
        actions.setAccessibilityLabel("Actions")
        actionsButton = actions
        super.init(fill: Palette.sidebar)
        recoveryButton = LinkButton("") { [weak self] in
            if let recovery = self?.recovery { commands.run(recovery) }
        }
        recoveryButton.tint = Palette.accent
        let row = NSStackView.row([label, recoveryButton, NSStackView.spacer, actions], spacing: 8)
        addSubview(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Metrics.footer),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func show(_ status: Status, recoveryTitle: String?) {
        if label.stringValue != status.text {
            label.stringValue = status.text
            label.toolTip = status.text
        }
        label.textColor = switch status.tone {
        case .normal: Palette.muted
        case .warning: Palette.warning
        case .error: Palette.error
        }
        recovery = status.recovery
        recoveryButton.title = recoveryTitle ?? ""
        recoveryButton.isHidden = recoveryTitle == nil
    }
}

final class LinkButton: NSButton {
    private let onClick: () -> Void
    var tint = Palette.muted { didSet { updateTitle() } }

    init(_ title: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        isBordered = false
        translatesAutoresizingMaskIntoConstraints = false
        target = self
        action = #selector(clicked)
        self.title = title
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    override var title: String { didSet { updateTitle() } }

    private func updateTitle() {
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: tint]
        )
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func clicked() { onClick() }
}
