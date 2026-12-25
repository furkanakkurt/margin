import AppKit

/// A panel that takes keyboard input while another app stays active, which is what keeps a fullscreen app in its Space.
final class NotePanel: NSPanel {
    var onEscape: (() -> Void)?
    var onCloseButton: (() -> Void)?

    init(contentRect: NSRect) {
        // The nonactivating style only takes full effect when it is present from the start.
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        title = "Margin"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications]
        animationBehavior = .none
        minSize = PanelPlacement.minimumSize
        isOpaque = false
        backgroundColor = .clear
        // All colors are sRGB. In the display's own space, macOS would cache about 1 MB per color conversion.
        colorSpace = .sRGB
        isRestorable = false
        tabbingMode = .disallowed
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        // Margin is usually not the active app, so AppKit may neither offer the event to its menu nor find this
        // panel when a menu item looks for the first responder.
        if let action = Self.editAction(for: event), firstResponder?.tryToPerform(action, with: nil) == true { return true }
        return NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
    }

    private static func editAction(for event: NSEvent) -> Selector? {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        return switch (event.charactersIgnoringModifiers?.lowercased(), modifiers) {
        case ("x", .command): #selector(NSText.cut)
        case ("c", .command): #selector(NSText.copy(_:))
        case ("v", .command): #selector(NSText.paste)
        case ("a", .command): #selector(NSText.selectAll)
        case ("z", .command): Selector(("undo:"))
        case ("z", [.command, .shift]): Selector(("redo:"))
        default: nil
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func performClose(_ sender: Any?) {
        onCloseButton?()
    }

    override func close() {
        onCloseButton?()
    }
}
