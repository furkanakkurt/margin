import AppKit
import Testing
@testable import Margin
@testable import MarginCore

/// Everything here shares NSApp and its menu, so the suites run one after the other.
@Suite(.serialized) enum AppTests {}

@MainActor
final class FakeRegistrar: HotKeyRegistrar {
    var onPress: (() -> Void)?
    var refused: Set<UInt32> = []
    private(set) var active: [Int: HotKey] = [:]
    private var next = 1

    func register(_ hotKey: HotKey) -> Int? {
        guard !refused.contains(hotKey.keyCode) else { return nil }
        defer { next += 1 }
        active[next] = hotKey
        return next
    }

    func unregister(_ token: Int) { active[token] = nil }
}

/// The whole app around a temporary vault. The panel is never ordered in, so tests don't touch the user's screen.
@MainActor
final class AppHarness {
    let folder: URL
    let vaultURL: URL
    let preferences: Preferences
    let workspace: WorkspaceController
    let controller: PanelController
    let recovery: RecoveryStore
    private var clock = Date(timeIntervalSince1970: 1_798_200_000)

    var panel: NotePanel { controller.panel }
    var editor: EditorController { workspace.active!.editor! }
    var overlay: (any OverlayLayer)? { workspace.view.overlays.top }

    init(_ files: [String: String] = [:], size: NSSize = PanelPlacement.defaultSize, theme: Theme = .dark, isShortcutTaken: Bool = false) async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appending(path: "margin-app-" + UUID().uuidString)
        vaultURL = folder.appending(path: "Vault", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        for (path, text) in files {
            let url = vaultURL.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        preferences = Preferences(defaults: MemoryPreferences())
        preferences.theme = theme
        recovery = try RecoveryStore(folder: folder.appending(path: "Recovery"))
        let hotKey = HotKeyService(registrar: FakeRegistrar(), isUsedBySystem: { _ in isShortcutTaken }, onPress: {})
        try? hotKey.bind(.standard)
        let fixed = clock
        workspace = WorkspaceController(preferences: preferences, recovery: recovery, hotKey: hotKey, now: { fixed })
        let workspace = workspace
        controller = PanelController(content: workspace.view, preferences: preferences) { workspace.focusTarget }
        workspace.panelController = controller
        NSApp.mainMenu = workspace.commands.mainMenu()
        panel.setContentSize(size)
        try await workspace.attach(VaultRoot(url: vaultURL))
    }

    func tearDown() {
        workspace.vault?.detach()
        workspace.notes.forEach { $0.close() }
        try? FileManager.default.removeItem(at: folder)
    }

    func disk(_ path: String) -> String? {
        (try? Data(contentsOf: vaultURL.appending(path: path))).map { String(decoding: $0, as: UTF8.self) }
    }

    func files() throws -> Set<String> {
        Set(try FileManager.default.subpathsOfDirectory(atPath: vaultURL.path).filter { $0.hasSuffix(".md") })
    }

    private static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "z": 6, "v": 9, "b": 11, "w": 13, "t": 17, "]": 30, "o": 31, "[": 33, "i": 34,
        "p": 35, "l": 37, "k": 40, ",": 43, "n": 45, "f": 3, "return": 36, "tab": 48, "escape": 53, "down": 125, "up": 126,
    ]

    /// Sends a key to the panel the way AppKit does: key equivalents first, then the first responder.
    func press(_ key: String, _ modifiers: NSEvent.ModifierFlags = []) {
        let source = CGEvent(keyboardEventSource: nil, virtualKey: Self.keyCodes[key]!, keyDown: true)!
        source.flags = CGEventFlags(rawValue: UInt64(modifiers.rawValue))
        let typed = NSEvent(cgEvent: source)!
        // Menus match shifted shortcuts only on events that come from a CGEvent.
        if modifiers.contains(.command), panel.performKeyEquivalent(with: typed) { return }
        // Text views ignore events without a window, which a CGEvent can't carry.
        panel.firstResponder?.keyDown(with: NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: typed.modifierFlags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, characters: typed.characters!,
            charactersIgnoringModifiers: typed.charactersIgnoringModifiers!, isARepeat: false, keyCode: typed.keyCode
        )!)
    }

    func pressReturn() { press("return") }
    func pressEscape() { press("escape") }

    /// Types into whatever has focus. A real key event ends with a closed undo step, so this closes it as well.
    func type(_ text: String) {
        guard let view = panel.firstResponder as? NSTextView else { return }
        let history = view.undoManager
        history?.groupsByEvent = false
        history?.beginUndoGrouping()
        view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        history?.endUndoGrouping()
        history?.groupsByEvent = true
    }

    func wait(_ message: String = "", sourceLocation: SourceLocation = #_sourceLocation, until condition: () -> Bool) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("timed out \(message)", sourceLocation: sourceLocation)
    }

    func open(_ path: String) async {
        await workspace.openAndWait(VaultPath(path)!)
    }

    /// Renders the panel's contents to a PNG when MARGIN_SNAPSHOTS names a folder.
    func snapshot(_ name: String) throws {
        guard let target = ProcessInfo.processInfo.environment["MARGIN_SNAPSHOTS"] else { return }
        let view = panel.contentView!.superview!
        view.layoutSubtreeIfNeeded()
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        panel.effectiveAppearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: image) }
        let folder = URL(fileURLWithPath: target, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try image.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name + ".png"))
    }
}

extension NSView {
    func descendants<View: NSView>(of type: View.Type) -> [View] {
        subviews.flatMap { view in (view as? View).map { [$0] } ?? [] } + subviews.flatMap { $0.descendants(of: type) }
    }
}

let sampleNote = """
---
tags: [reading, attention]
---
Highlights from **The Shape of Attention**, with *notes* and `code`.

## Key ideas
- [x] Skim the introduction
- [ ] Compare with [[Deep Work]] and [the source](https://example.com/article)
- Turkish and emoji: çalışma, İstanbul 🌿

> Attention is finite. Spend it on purpose.

```swift
let focus = "one thing"
```
"""

let sampleVault = [
    "Reading/The Shape of Attention.md": sampleNote,
    "Reading/Deep Work.md": "Notes on deep work.\n",
    "Reading/Articles/On Slowness.md": "Slow is smooth.\n",
    "Concepts/Focus.md": "One thing at a time.\n",
    "Concepts/Index.md": "a\n",
    "Projects/Index.md": "b\n",
    "Projects/Kitchen.md": "Tiles, paint.\n",
    "Inbox.md": "Loose thoughts.\n",
]
