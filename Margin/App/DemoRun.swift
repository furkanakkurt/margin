#if DEBUG || MARGIN_PROFILE
import AppKit
import MarginCore
import MarginFixtures

final class MemoryPreferences: PreferenceStore {
    private var values: [String: Any] = [:]
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

/// Runs the app on sample notes in its temporary folder, for UI tests, screenshots and measurements. Release builds
/// leave it out. `--demo` shows a small vault, `--screenshots` renders it to PNG files, `--profile` measures a large
/// one, `--focus` cycles the panel over whichever app is in front.
@MainActor
enum DemoRun {
    private static let folder = FileManager.default.temporaryDirectory.appending(path: "margin-demo-" + UUID().uuidString)

    static func finish(_ status: Int32) -> Never {
        try? FileManager.default.removeItem(at: folder)
        exit(status)
    }

    static func delegate(for arguments: [String]) -> AppDelegate? {
        let run: (WorkspaceController, PanelController) async throws -> Void
        if arguments.contains("--demo") {
            run = demo
        } else if arguments.contains("--screenshots") {
            run = screenshots
        } else if arguments.contains("--profile") {
            run = { try await ProfileRun(workspace: $0, controller: $1).run() }
        } else if arguments.contains("--focus") {
            run = { try await FocusRun(workspace: $0, controller: $1).run() }
        } else {
            return nil
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        return AppDelegate(preferences: Preferences(defaults: MemoryPreferences()), supportFolder: folder.appending(path: "Support")) { workspace, controller in
            do {
                try await run(workspace, controller)
            } catch {
                print("failed: \(error)")
                finish(1)
            }
        }
    }

    static func makeVault(_ name: String, notes: Int = 0, extra: [String: String] = [:]) async throws -> VaultRoot {
        let url = folder.appending(path: name, directoryHint: .isDirectory)
        return try await Task.detached {
            if notes > 0 { try FixtureVault.create(at: url, notes: notes) }
            for (path, text) in extra {
                let file = url.appending(path: path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file)
            }
            return try VaultRoot(url: url)
        }.value
    }

    private static let article = """
        A floating note keeps the reader *in context*. Two points to check:

        - Does the page stay in the same place?
        - Does typing start at once?

        - [x] Find the original study
        - [ ] Compare with [[Attention residue]]

        > Switching tasks leaves part of our attention on the previous task.

        [Source](https://example.com/attention)

        ```swift
        let focus = panel.isKeyWindow
        ```

        """

    private static func demo(_ workspace: WorkspaceController, _ controller: PanelController) async throws {
        try await openSampleNotes(in: workspace)
        controller.show()
    }

    private static func openSampleNotes(in workspace: WorkspaceController) async throws {
        let root = try await makeVault("Notes", extra: [
            "Reading/Floating notes.md": article,
            "Reading/Attention residue.md": "Part of the attention stays on the previous task.\n",
            "Reading/Articles/Slow reading.md": "Read less, but read it twice.\n",
            "Concepts/Focus.md": "One thing at a time.\n",
            "Concepts/Working memory.md": "Holds about four items.\n",
            "Daily/2026-01-05.md": "- [ ] Finish the attention article\n",
            "Projects/Garden.md": "Herbs near the kitchen door.\n",
            "Projects/Reading list.md": "- [ ] Three open articles\n",
            "Inbox.md": "Loose thoughts.\n",
        ])
        try await workspace.attach(root)
        await workspace.openAndWait(VaultPath("Reading/Attention residue.md")!)
        await workspace.openAndWait(VaultPath("Reading/Floating notes.md")!)
    }

    /// Never shows the panel, so that nothing typed on this Mac can end up in an image.
    private static func screenshots(_ workspace: WorkspaceController, _ controller: PanelController) async throws {
        try await openSampleNotes(in: workspace)
        let output = FileManager.default.temporaryDirectory.appending(path: "margin-screenshots", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        func bitmap(_ size: NSSize) -> NSBitmapImageRep {
            let image = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            )!
            image.size = size
            return image
        }
        func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(300))
            let frame = controller.panel.contentView!.superview!
            let image = bitmap(frame.bounds.size)
            frame.cacheDisplay(in: frame.bounds, to: image)
            let rounded = bitmap(frame.bounds.size)
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rounded)
            NSBezierPath(roundedRect: frame.bounds, xRadius: 12, yRadius: 12).addClip()
            image.draw(in: frame.bounds)
            NSGraphicsContext.current = nil
            try rounded.representation(using: .png, properties: [:])!.write(to: output.appending(path: name + ".png"))
        }
        func show(_ width: CGFloat, _ theme: Theme) {
            workspace.preferences.theme = theme
            controller.panel.setContentSize(NSSize(width: width, height: 540))
        }
        show(440, .dark)
        try await capture("editor-dark")
        workspace.commands.run(.showActions)
        try await capture("actions-dark")
        workspace.view.overlays.dismissAll()
        show(760, .light)
        workspace.commands.run(.toggleExplorer)
        try await capture("explorer-light")
        print(output.path)
        finish(0)
    }
}
#endif
