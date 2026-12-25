import AppKit
import Testing
@testable import Margin

/// Renders the interface at each required size and theme. Set MARGIN_SNAPSHOTS to a folder to keep the images.
extension AppTests {
@MainActor
@Suite(.serialized) struct SnapshotTests {
    @Test(arguments: [340.0, 440, 760], [Theme.dark, .light])
    func rendersAt(_ width: Double, _ theme: Theme) async throws {
        let app = try await AppHarness(sampleVault, size: NSSize(width: width, height: 540), theme: theme)
        defer { app.tearDown() }
        if width >= 620 { app.press("s", [.command, .option]) }
        await app.open("Reading/Deep Work.md")
        await app.open("Reading/The Shape of Attention.md")
        let name = "\(Int(width))-\(theme.rawValue.lowercased())"
        try app.snapshot(name)
        if width < 620 {
            app.press("s", [.command, .option])
            try app.snapshot(name + "-drawer")
            app.pressEscape()
        }
        app.press("k", .command)
        try app.snapshot(name + "-actions")
        #expect(app.overlay is PickerLayer)
    }

    @Test(arguments: [340.0, 760.0]) func largeTextAndLongPathsStayInsideThePanel(_ width: Double) async throws {
        let folder = "A folder with a rather long name/Another folder with a long name"
        let app = try await AppHarness(
            ["\(folder)/A note whose title is much longer than the panel is wide.md": "Large text\n\n- [ ] A task that wraps over several lines"],
            size: NSSize(width: width, height: 540)
        )
        defer { app.tearDown() }
        app.preferences.fontSize = 24
        await app.open("\(folder)/A note whose title is much longer than the panel is wide.md")
        app.panel.layoutIfNeeded()
        let bounds = app.workspace.view.bounds
        for control in app.workspace.view.descendants(of: NSControl.self) where !control.isHiddenOrHasHiddenAncestor && control.enclosingScrollView == nil {
            #expect(bounds.insetBy(dx: -0.5, dy: -0.5).contains(control.convert(control.bounds, to: app.workspace.view)), "\(control)")
        }
        try app.snapshot("large-\(Int(width))")
    }

    @Test(arguments: [NSSize(width: 340, height: 280), PanelPlacement.defaultSize])
    func everySheetFitsThePanelWithoutResizingIt(_ size: NSSize) async throws {
        let app = try await AppHarness(["A.md": "a", "Folder/B.md": "b"], size: size, isShortcutTaken: true)
        defer { app.tearDown() }
        await app.open("A.md")
        let commands: [CommandID] = [.newNote, .newFolder, .settings, .recoverDrafts, .showActions, .quickSwitcher, .dailyNote]
        for id in commands {
            app.workspace.commands.run(id)
            await app.wait("\(id)") { app.overlay != nil }
            app.panel.layoutIfNeeded()
            let layer = try #require(app.overlay)
            let host = app.workspace.view.bounds
            #expect(host.size == size, "\(id) resized the panel")
            #expect(host.contains(layer.frame), "\(id) leaves the panel: \(layer.frame)")
            try app.snapshot("fit-\(Int(size.width))-\(id)")
            app.workspace.view.overlays.dismissAll()
        }
    }

    @Test func aTakenShortcutIsExplainedOnTheEmptyScreen() async throws {
        let app = try await AppHarness(isShortcutTaken: true)
        defer { app.tearDown() }
        app.workspace.refresh()
        let button = try #require(app.workspace.view.descendants(of: NSButton.self).first { $0.title == "Choose a Shortcut…" })
        try app.snapshot("shortcut-taken")
        button.performClick(nil)
        #expect(app.overlay is SettingsSheet)
        try app.snapshot("shortcut-taken-settings")
    }

    /// VoiceOver reads an unlabeled button as just "button".
    @Test func everyControlHasAnAccessibleName() async throws {
        let app = try await AppHarness(["A.md": "- [ ] task", "B/C.md": "c"], size: NSSize(width: 760, height: 540))
        defer { app.tearDown() }
        await app.open("A.md")
        app.press("s", [.command, .option])
        func audit(_ screen: String) {
            app.panel.layoutIfNeeded()
            let controls = app.workspace.view.descendants(of: NSControl.self).filter {
                !$0.isHiddenOrHasHiddenAncestor && $0.acceptsFirstResponder && $0.isAccessibilityElement() && !($0 is NSScroller)
            }
            for control in controls {
                let names = [control.accessibilityLabel(), control.accessibilityTitle(), control.accessibilityPlaceholderValue()]
                #expect(names.contains { $0?.isEmpty == false }, "\(screen): \(control)")
            }
        }
        audit("editor")
        for (key, modifiers) in [("k", NSEvent.ModifierFlags.command), ("o", .command), ("n", .command), ("n", [.command, .shift]), (",", .command)] {
            app.press(key, modifiers)
            #expect(app.overlay != nil)
            audit("\(type(of: app.overlay!))")
            app.pressEscape()
        }
    }
}
}

private extension NSView {
    func descendants<View: NSView>(of type: View.Type) -> [View] {
        subviews.flatMap { view in (view as? View).map { [$0] } ?? [] } + subviews.flatMap { $0.descendants(of: type) }
    }
}
