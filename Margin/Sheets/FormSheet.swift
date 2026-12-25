import AppKit

/// A card in the middle of the panel with a title, a column of rows and a button row.
class FormSheet: OverlayCard, OverlayLayer {
    let body = NSStackView.column([], spacing: 10)
    private let buttons = NSStackView.row([], spacing: 8)
    private let errorLabel = NSTextField.paragraph("", color: Palette.error)
    private let scrollView = NSScrollView()
    private let preferredWidth: CGFloat
    var onCancel: (() -> Void)?
    var submit: (() -> Void)?
    var focus: NSView?

    var isForm: Bool { true }
    var initialFocus: NSView? { focus ?? self }
    override var acceptsFirstResponder: Bool { true }

    init(title: String, width: CGFloat = 380) {
        preferredWidth = width
        super.init()
        let titleLabel = NSTextField.label(title, size: 14, weight: .semibold)
        let document = FormDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(body)
        body.pin(to: document)
        scrollView.documentView = document
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        errorLabel.isHidden = true
        buttons.setHuggingPriority(.defaultLow, for: .horizontal)
        buttons.addArrangedSubview(NSStackView.spacer)

        let column = NSStackView.column([titleLabel, scrollView, errorLabel, buttons], spacing: 12)
        column.detachesHiddenViews = true
        addSubview(column)
        column.pin(to: self, inset: 16)
        let fitsContent = scrollView.heightAnchor.constraint(equalTo: body.heightAnchor)
        fitsContent.priority = .belowWindowSize
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            fitsContent,
        ])
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
    }

    func add(_ view: NSView) {
        body.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    /// A caption above a control.
    func add(_ caption: String, _ view: NSView) {
        add(NSStackView.column([NSTextField.label(caption, size: 11, weight: .medium, color: Palette.muted), view], spacing: 4))
    }

    @discardableResult
    func addButton(_ title: String, role: TextButton.Role = .normal, _ action: @escaping () -> Void) -> TextButton {
        let button = TextButton(title, role: role, onClick: action)
        buttons.addArrangedSubview(button)
        if role == .primary { submit = { [weak button] in if button?.isEnabled == true { action() } } }
        return button
    }

    func addCancelButton(_ title: String = "Cancel") {
        addButton(title) { [weak self] in (self?.superview as? OverlayHost)?.cancelTop() }
    }

    func showError(_ message: String?) {
        errorLabel.stringValue = message ?? ""
        errorLabel.isHidden = message == nil
        if let message {
            NSAccessibility.post(element: errorLabel, notification: .announcementRequested, userInfo: [
                .announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
    }

    /// Return in a field submits the form.
    func submits(_ field: InputField) {
        field.onCommand = { [weak self] command in
            guard command == #selector(NSResponder.insertNewline) else { return false }
            self?.submit?()
            return true
        }
    }

    func dismiss() { (superview as? OverlayHost)?.dismiss(self) }
    func didCancel() { onCancel?() }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\r" { submit?() } else { super.keyDown(with: event) }
    }

    func place(in host: NSView) -> [NSLayoutConstraint] {
        let width = widthAnchor.constraint(equalToConstant: preferredWidth)
        width.priority = .belowWindowSize
        return [
            width,
            widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor, constant: -24),
            heightAnchor.constraint(lessThanOrEqualTo: host.heightAnchor, constant: -Metrics.tabStrip - 24),
            centerXAnchor.constraint(equalTo: host.centerXAnchor),
            centerYAnchor.constraint(equalTo: host.centerYAnchor, constant: Metrics.tabStrip / 2),
        ]
    }
}

extension NSLayoutConstraint.Priority {
    /// Anything stronger makes AppKit grow the panel instead of shrinking the view.
    static let belowWindowSize = Self(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 10)
}

private final class FormDocument: NSView {
    override var isFlipped: Bool { true }
}

/// A form with a message and buttons only.
@MainActor
extension FormSheet {
    static func question(
        _ title: String, _ message: String, confirm: String, role: TextButton.Role = .primary, action: @escaping () -> Void
    ) -> FormSheet {
        let sheet = FormSheet(title: title, width: 340)
        sheet.add(NSTextField.paragraph(message, color: Palette.text))
        sheet.addCancelButton()
        sheet.addButton(confirm, role: role) { [weak sheet] in
            sheet?.dismiss()
            action()
        }
        return sheet
    }
}

/// A pop-up menu over a fixed set of values.
final class ChoiceButton<Value: Equatable>: NSPopUpButton {
    private var values: [Value] = []
    private var onSelect: ((Value) -> Void)?

    convenience init(_ options: [(title: String, value: Value)], selected: Value, label: String, onSelect: @escaping (Value) -> Void) {
        self.init(frame: .zero, pullsDown: false)
        translatesAutoresizingMaskIntoConstraints = false
        controlSize = .regular
        font = .systemFont(ofSize: 12)
        values = options.map(\.value)
        self.onSelect = onSelect
        for option in options {
            // addItem(withTitle:) drops earlier items with the same title.
            menu?.addItem(NSMenuItem(title: option.title, action: nil, keyEquivalent: ""))
        }
        selectItem(at: values.firstIndex(of: selected) ?? 0)
        setAccessibilityLabel(label)
        target = self
        action = #selector(changed)
    }

    var value: Value { values[max(indexOfSelectedItem, 0)] }

    @objc private func changed() { onSelect?(value) }
}

/// A small multi-line plain text field.
final class TextArea: NSView, NSTextViewDelegate {
    let textView = NSTextView()
    var onChange: (() -> Void)?

    init(_ text: String, label: String, height: CGFloat, isEditable: Bool = true, isMonospaced: Bool = false) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let background = FillView(fill: Palette.field)
        background.cornerRadius = 6
        background.border = Palette.divider
        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        textView.isRichText = false
        textView.isEditable = isEditable
        textView.allowsUndo = isEditable
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.drawsBackground = false
        textView.font = isMonospaced ? .monospacedSystemFont(ofSize: 11, weight: .regular) : .systemFont(ofSize: 12)
        textView.textColor = Palette.text
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.autoresizingMask = .width
        textView.isVerticallyResizable = true
        textView.string = text
        textView.delegate = self
        textView.setAccessibilityLabel(label)
        addSubview(background)
        addSubview(scrollView)
        background.pin(to: self)
        scrollView.pin(to: self, inset: 1)
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    var text: String {
        get { textView.string }
        set { textView.string = newValue }
    }

    func textDidChange(_ notification: Notification) { onChange?() }

    // Tab moves on to the next control, as in the other fields.
    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation): window?.cancelOperation(nil)
        case #selector(NSResponder.insertTab): window?.selectNextKeyView(nil)
        case #selector(NSResponder.insertBacktab): window?.selectPreviousKeyView(nil)
        default: return false
        }
        return true
    }
}
