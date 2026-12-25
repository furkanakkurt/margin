import AppKit

/// A view with a dynamic background color. Only this layer is affected by the opacity setting.
class FillView: NSView {
    var fill: NSColor? { didSet { needsDisplay = true } }
    var fillOpacity: CGFloat = 1 { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 0 { didSet { needsDisplay = true } }
    var border: NSColor? { didSet { needsDisplay = true } }

    init(fill: NSColor? = nil) {
        self.fill = fill
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    override func draw(_ dirtyRect: NSRect) {
        let isOutlined = border != nil
        let shape = NSBezierPath(
            roundedRect: isOutlined ? bounds.insetBy(dx: 0.5, dy: 0.5) : bounds, xRadius: cornerRadius, yRadius: cornerRadius
        )
        if let fill {
            fill.withAlphaComponent(fill.alphaComponent * fillOpacity).setFill()
            shape.fill()
        }
        if let border {
            border.setStroke()
            shape.stroke()
        }
    }
}

final class Divider: FillView {
    init(isVertical: Bool = false) {
        super.init(fill: Palette.divider)
        (isVertical ? widthAnchor : heightAnchor).constraint(equalToConstant: 1).isActive = true
    }
}

extension NSTextField {
    static func label(
        _ text: String = "", size: CGFloat = 12, weight: NSFont.Weight = .regular, color: NSColor = Palette.text
    ) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    static func paragraph(_ text: String, color: NSColor = Palette.muted) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = color
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
}

/// A borderless symbol button with hover and keyboard focus states.
final class IconButton: NSButton {
    private let onClick: () -> Void
    private var isHovered = false { didSet { needsDisplay = true } }
    var isOn = false { didSet { needsDisplay = true } }

    init(_ symbol: String, label: String, size: CGFloat = 13, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        imagePosition = .imageOnly
        setSymbol(symbol, label: label, size: size)
        target = self
        action = #selector(clicked)
        setButtonType(.momentaryChange)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 24), heightAnchor.constraint(equalToConstant: 22),
        ])
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    func setSymbol(_ symbol: String, label: String, size: CGFloat = 13) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))
        toolTip = label
        setAccessibilityLabel(label)
    }

    @objc private func clicked() { onClick() }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered && isEnabled || isOn {
            (isOn ? Palette.selection : Palette.hover).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        }
        contentTintColor = isOn ? Palette.accent : Palette.muted
        super.draw(dirtyRect)
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
    }
}

/// A text button. The primary one is filled with the accent color and answers to Return.
final class TextButton: NSButton {
    enum Role { case primary, normal, destructive }

    private let role: Role
    private let onClick: () -> Void

    init(_ title: String, role: Role = .normal, onClick: @escaping () -> Void) {
        self.role = role
        self.onClick = onClick
        super.init(frame: .zero)
        self.title = title
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        font = .systemFont(ofSize: 12, weight: .medium)
        target = self
        action = #selector(clicked)
        if role == .primary { keyEquivalent = "\r" }
        heightAnchor.constraint(equalToConstant: 26).isActive = true
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    override var intrinsicContentSize: NSSize {
        let size = (title as NSString).size(withAttributes: [.font: font!])
        return NSSize(width: ceil(size.width) + 24, height: 26)
    }

    override var isEnabled: Bool { didSet { needsDisplay = true } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func clicked() { onClick() }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        let foreground: NSColor
        switch role {
        case .primary:
            Palette.accent.withAlphaComponent(isHighlighted ? 0.8 : 1).setFill()
            foreground = Palette.onAccent
        case .normal, .destructive:
            (isHighlighted ? Palette.selection : Palette.hover).setFill()
            foreground = role == .destructive ? Palette.error : Palette.text
        }
        if !isEnabled { NSGraphicsContext.current?.cgContext.setAlpha(0.45) }
        shape.fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: font!, .foregroundColor: foreground]
        let size = (title as NSString).size(withAttributes: attributes)
        (title as NSString).draw(
            at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attributes
        )
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
}

/// A single-line field that matches the panel instead of the system bezel.
final class InputField: NSView, NSTextFieldDelegate {
    let field = NSTextField()
    var onChange: ((String) -> Void)?
    /// Handles arrow keys, Return and Escape. Return true to consume the command.
    var onCommand: ((Selector) -> Bool)?
    private let background = FillView(fill: Palette.field)

    var text: String {
        get { field.stringValue }
        set { field.stringValue = newValue }
    }

    init(placeholder: String, label: String? = nil) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        background.cornerRadius = 6
        background.border = Palette.divider
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = Palette.text
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder, attributes: [.foregroundColor: Palette.muted, .font: NSFont.systemFont(ofSize: 13)]
        )
        field.setAccessibilityLabel(label ?? placeholder)
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(background)
        addSubview(field)
        background.pin(to: self)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    func controlTextDidBeginEditing(_ notification: Notification) { background.border = Palette.accent }
    func controlTextDidEndEditing(_ notification: Notification) { background.border = Palette.divider }

    func controlTextDidChange(_ notification: Notification) {
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() == true { return }
        onChange?(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if onCommand?(selector) == true { return true }
        // AppKit would end editing and keep Escape to itself.
        guard selector == #selector(NSResponder.cancelOperation) else { return false }
        window?.cancelOperation(nil)
        return true
    }
}

extension NSView {
    func pin(to other: NSView, inset: CGFloat = 0) {
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: inset),
            trailingAnchor.constraint(equalTo: other.trailingAnchor, constant: -inset),
            topAnchor.constraint(equalTo: other.topAnchor, constant: inset),
            bottomAnchor.constraint(equalTo: other.bottomAnchor, constant: -inset),
        ])
    }
}

extension NSStackView {
    static func row(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = spacing
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    static func column(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.spacing = spacing
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    static var spacer: NSView {
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.setContentHuggingPriority(.init(1), for: .horizontal)
        view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return view
    }
}
