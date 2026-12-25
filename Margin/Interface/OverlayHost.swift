import AppKit

/// Something shown above the editor, inside the panel. Real sheets and popovers would be separate windows, which
/// can end up in another Space than the fullscreen app underneath.
@MainActor
protocol OverlayLayer: NSView {
    var initialFocus: NSView? { get }
    /// Forms block note commands while they are open. Lists don't.
    var isForm: Bool { get }
    func place(in host: NSView) -> [NSLayoutConstraint]
    /// Called when Escape or an outside click closes the layer.
    func didCancel()
}

extension OverlayLayer {
    func didCancel() {}
}

/// Stacks overlay layers and gives focus back to where it was when a layer closes.
final class OverlayHost: NSView {
    private struct Entry {
        let layer: any OverlayLayer
        let previousResponder: NSResponder?
    }

    private var entries: [Entry] = []
    var fallbackResponder: (() -> NSResponder?)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    var top: (any OverlayLayer)? { entries.last?.layer }
    var hasForm: Bool { entries.contains { $0.layer.isForm } }

    func present(_ layer: any OverlayLayer) {
        entries.append(Entry(layer: layer, previousResponder: currentResponder))
        isHidden = false
        addSubview(layer)
        NSLayoutConstraint.activate(layer.place(in: self))
        layoutSubtreeIfNeeded()
        needsDisplay = true
        if let focus = layer.initialFocus { window?.makeFirstResponder(focus) }
    }

    /// While a field is being edited the window's first responder is a shared field editor, so remember the field.
    private var currentResponder: NSResponder? {
        let responder = window?.firstResponder
        if let editor = responder as? NSTextView, editor.isFieldEditor { return editor.delegate as? NSResponder }
        return responder
    }

    func cancelTop() {
        guard let layer = top else { return }
        dismiss(layer)
        layer.didCancel()
    }

    /// Removes a layer and everything above it.
    func dismiss(_ layer: any OverlayLayer) {
        guard let index = entries.firstIndex(where: { $0.layer === layer }) else { return }
        let removed = entries[index...]
        entries.removeSubrange(index...)
        removed.forEach { $0.layer.removeFromSuperview() }
        isHidden = entries.isEmpty
        needsDisplay = true

        let previous = removed.first?.previousResponder
        let isUsable = (previous as? NSView).map { $0.window === window } ?? false
        window?.makeFirstResponder(isUsable ? previous : fallbackResponder?())
    }

    func dismissLists() {
        if let list = entries.first(where: { !$0.layer.isForm })?.layer { dismiss(list) }
    }

    func dismissAll() {
        if let first = entries.first?.layer { dismiss(first) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hasForm else { return }
        NSColor.black.withAlphaComponent(0.3).setFill()
        bounds.fill()
    }

    override func mouseDown(with event: NSEvent) { cancelTop() }
    override func rightMouseDown(with event: NSEvent) { cancelTop() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { false }
}

/// The rounded, opaque card behind every layer.
class OverlayCard: FillView {
    init() {
        super.init(fill: Palette.raised)
        cornerRadius = 10
        border = Palette.divider
        shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = .black.withAlphaComponent(0.35)
            shadow.shadowBlurRadius = 18
            shadow.shadowOffset = NSSize(width: 0, height: -6)
            return shadow
        }()
        wantsLayer = true
    }

    // A click on the card's padding must not reach the host, which would close the layer.
    override func mouseDown(with event: NSEvent) {}
}
