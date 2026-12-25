import AppKit
import os

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    let panel: NotePanel
    var onHide: (() -> Void)?
    var onShow: (() -> Void)?
    var onFocusLost: (() -> Void)?

    private let preferences: Preferences
    private let focusTarget: () -> NSResponder?
    private let log = Logger(subsystem: "local.margin.editor", category: "panel")
    private let signposter = OSSignposter(subsystem: "local.margin.editor", category: "panel")

    init(content: NSView, preferences: Preferences, focusTarget: @escaping () -> NSResponder?) {
        self.preferences = preferences
        self.focusTarget = focusTarget
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1_280, height: 800)
        panel = NotePanel(contentRect: PanelPlacement.initialFrame(in: visible))
        super.init()
        panel.contentView = content
        panel.delegate = self
        panel.onCloseButton = { [weak self] in self?.hide() }
        applyAppearance()

        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(displaysChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        let behavior = panel.collectionBehavior.rawValue
        log.info("panel level \(self.panel.level.rawValue) behavior \(behavior)")
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        isVisible ? hide() : show()
    }

    /// Only call in direct response to the user, because it takes keyboard focus.
    func show() {
        let interval = signposter.beginInterval("summon")
        if !panel.isVisible { restoreFrame() }
        panel.orderFrontRegardless()
        panel.makeKey()
        focusEditor()
        onShow?()
        signposter.endInterval("summon", interval)
    }

    /// Brings the panel back without focus, for a problem that appeared after hiding.
    func showWithoutFocus() {
        if !panel.isVisible { restoreFrame() }
        panel.orderFrontRegardless()
    }

    func hide() {
        guard panel.isVisible else { return }
        saveFrame()
        panel.orderOut(nil)
        onHide?()
    }

    func focusEditor() {
        if let target = focusTarget() { panel.makeFirstResponder(target) }
    }

    func applyAppearance() {
        panel.appearance = switch preferences.theme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    // MARK: Placement

    private func restoreFrame() {
        guard let screen = NSScreen.underPointer else { return }
        let visible = screen.visibleFrame
        let frame = preferences.placements[screen.stableID]?.frame(in: visible)
            ?? PanelPlacement.initialFrame(in: visible)
        panel.setFrame(frame, display: false)
    }

    private func saveFrame() {
        guard let screen = panel.screen else { return }
        preferences.placements[screen.stableID] = PanelPlacement(frame: panel.frame, in: screen.visibleFrame)
    }

    @objc private func displaysChanged() {
        guard panel.isVisible, let screen = panel.screen ?? NSScreen.underPointer else { return }
        panel.setFrame(PanelPlacement(frame: panel.frame, in: screen.visibleFrame).frame(in: screen.visibleFrame), display: true)
    }

    func windowDidMove(_ notification: Notification) {
        if panel.isVisible, NSEvent.pressedMouseButtons == 0 { saveFrame() }
    }

    func windowDidEndLiveResize(_ notification: Notification) { saveFrame() }

    func windowDidResignKey(_ notification: Notification) { onFocusLost?() }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hide()
        return false
    }
}
