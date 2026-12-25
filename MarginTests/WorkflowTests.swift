import AppKit
import Testing
@testable import Margin
@testable import MarginCore

extension AppTests {
@MainActor
@Suite(.serialized) struct WorkflowTests {
    private func path(_ string: String) -> VaultPath { VaultPath(string)! }

    // MARK: U01

    @Test func createsAFolderAndANoteThenSavesSwitchesAndReopensByKeyboard() async throws {
        let app = try await AppHarness(["Old.md": "old"])
        defer { app.tearDown() }

        app.press("n", [.command, .shift])
        app.type("Reading")
        app.pressReturn()
        await app.wait("folder") { app.workspace.vault!.listing.folders == [path("Reading")] && app.overlay == nil }

        app.press("s", [.command, .option])
        await app.wait("explorer") { app.workspace.view.explorer.selectedFolder == path("Reading") }
        app.press("n", .command)
        #expect(app.overlay is NewNoteSheet)
        app.press("a", .command)
        app.type("My note")
        app.pressReturn()
        await app.wait("note") { app.workspace.active?.path == path("Reading/My note.md") && app.workspace.active?.editor != nil }
        await app.wait("focus") { app.panel.firstResponder === app.editor.textView }
        app.type("First paragraph")
        app.press("s", .command)
        await app.wait("save") { app.disk("Reading/My note.md") == "First paragraph" }

        app.press("o", .command)
        app.type("old")
        await app.wait("results") { app.overlay != nil }
        try await Task.sleep(for: .milliseconds(100))
        app.pressReturn()
        await app.wait("switch") { app.workspace.active?.path == path("Old.md") }
        app.press("[", [.command, .shift])
        await app.wait("back") { app.workspace.active?.path == path("Reading/My note.md") }
        #expect(app.editor.text == "First paragraph")
        #expect(try app.files() == ["Old.md", "Reading/My note.md"])
    }

    @Test func cancellingEverySheetLeavesNoFiles() async throws {
        let app = try await AppHarness(["A.md": "a"])
        defer { app.tearDown() }
        await app.open("A.md")
        app.editor.textView.setSelectedRange(NSRange(location: 1, length: 0))
        let before = try FileManager.default.subpathsOfDirectory(atPath: app.vaultURL.path)

        for (key, modifiers) in [("n", NSEvent.ModifierFlags.command), ("n", [.command, .shift]), ("o", .command), ("t", .command), (",", .command), ("k", .command)] {
            app.press(key, modifiers)
            #expect(app.overlay != nil, "\(key)")
            app.type("Stray")
            app.pressEscape()
            #expect(app.overlay == nil, "\(key)")
            #expect(app.panel.firstResponder === app.editor.textView, "\(key)")
            #expect(app.editor.caret == 1)
        }
        #expect(try FileManager.default.subpathsOfDirectory(atPath: app.vaultURL.path) == before)
        #expect(app.editor.text == "a")
    }

    @Test func aTakenNameOffersTheExistingNoteOrANumber() async throws {
        let app = try await AppHarness(["Plan.md": "keep"])
        defer { app.tearDown() }
        app.press("n", .command)
        app.press("a", .command)
        app.type("plan")
        app.pressReturn()
        try await Task.sleep(for: .milliseconds(100))
        #expect(app.overlay is NewNoteSheet)
        try app.snapshot("sheet-new-note-collision")
        #expect(app.disk("Plan.md") == "keep")
        #expect(try app.files() == ["Plan.md"])
    }

    @Test func workspaceStateSurvivesARestart() async throws {
        let app = try await AppHarness(["A.md": String(repeating: "line\n", count: 200), "F/B.md": "b"])
        defer { app.tearDown() }
        await app.open("A.md")
        app.editor.textView.setSelectedRange(NSRange(location: 42, length: 0))
        await app.open("F/B.md")
        app.press("[", [.command, .shift])
        await app.wait { app.workspace.active?.path == path("A.md") }
        app.workspace.persist()

        try await app.workspace.attach(VaultRoot(url: app.vaultURL))
        #expect(app.workspace.notes.map(\.path) == [path("A.md"), path("F/B.md")])
        #expect(app.workspace.active?.path == path("A.md"))
        #expect(app.editor.caret == 42)
        if case .notLoaded = app.workspace.notes[1].content {} else { Issue.record("background tab was read eagerly") }
    }

    // MARK: U02

    @Test func actionsFilterByAliasSkipDisabledRowsAndRunOnce() async throws {
        let app = try await AppHarness(["A.md": "a"])
        defer { app.tearDown() }
        await app.open("A.md")
        let pinned = app.preferences.isStylingEnabled
        app.press("k", .command)
        app.type("syntax")
        app.pressReturn()
        #expect(app.preferences.isStylingEnabled == !pinned)
        #expect(app.overlay == nil)
        #expect(app.panel.firstResponder === app.editor.textView)

        // Only disabled matches: Return must do nothing and leave the list open.
        app.press("p", .command)
        app.type("checkbox")
        app.pressReturn()
        #expect(app.overlay is PickerLayer)
        app.press("k", .command)
        #expect(app.overlay == nil)
    }

    @Test func noDestructiveCommandIsPreselected() async throws {
        let app = try await AppHarness(["A.md": "a"])
        defer { app.tearDown() }
        let first = app.workspace.commands.sections(matching: "").first?.commands.first?.id
        #expect(first != .clearHistory && first != .quit)
        app.workspace.confirmClearHistory()
        app.pressReturn()
        #expect(app.overlay != nil)
    }

    @Test func menusAndActionsShareEveryCommand() async throws {
        let app = try await AppHarness()
        defer { app.tearDown() }
        #expect(Set(app.workspace.commands.commands.map(\.id)) == Set(CommandID.allCases))
        var inMenus: Set<String> = []
        func collect(_ menu: NSMenu) {
            for item in menu.items {
                if let id = item.representedObject as? String { inMenus.insert(id) }
                if let submenu = item.submenu { collect(submenu) }
            }
        }
        collect(NSApp.mainMenu!)
        let settingsOnly: Set<String> = ["changeVault", "reconnectVault", "clearHistory"]
        #expect(inMenus.union(settingsOnly) == Set(CommandID.allCases.map(\.rawValue)))

        var shortcuts: Set<String> = []
        for command in app.workspace.commands.commands {
            for shortcut in command.shortcuts { #expect(shortcuts.insert(shortcut.label).inserted, "\(shortcut.label)") }
        }
    }

    @Test func nestedLayersCloseOneAtATime() async throws {
        let app = try await AppHarness(["F/A.md": "a"])
        defer { app.tearDown() }
        app.press("n", .command)
        app.workspace.pickFolder { _ in }
        #expect(app.overlay is PickerLayer)
        app.pressEscape()
        #expect(app.overlay is NewNoteSheet)
        // A form blocks note commands behind it.
        app.press("t", .command)
        #expect(app.overlay is NewNoteSheet)
        app.pressEscape()
        #expect(app.overlay == nil)
    }

    @Test func undoIsSeparateForEachNote() async throws {
        let app = try await AppHarness(["A.md": "a", "B.md": "b"])
        defer { app.tearDown() }
        await app.open("A.md")
        app.editor.insertAtCursor("one ")
        await app.open("B.md")
        app.press("z", .command)
        #expect(app.editor.text == "b")
        await app.open("A.md")
        app.press("z", .command)
        #expect(app.editor.text == "a")
        app.press("z", [.command, .shift])
        #expect(app.editor.text == "one a")
    }

    @Test func compositionConsumesReturnAndEscape() async throws {
        let app = try await AppHarness(["A.md": "- a"])
        defer { app.tearDown() }
        await app.open("A.md")
        let view = app.editor.textView
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(app.editor.isComposing)
        #expect(await app.workspace.active!.session!.save() == true)
        #expect(app.disk("A.md") == "- a")
        view.insertText("か", replacementRange: view.markedRange())
        #expect(await app.workspace.active!.session!.save())
        #expect(app.disk("A.md") == "- aか")
    }

    @Test func pastedTextIsPlainWithUnixLineEndings() async throws {
        let app = try await AppHarness(["A.md": ""])
        defer { app.tearDown() }
        await app.open("A.md")
        let board = NSPasteboard(name: .init("margin-test"))
        board.clearContents()
        board.setString("a\r\n“b” -- c", forType: .string)
        #expect(app.editor.textView.readSelection(from: board, type: .string))
        #expect(app.editor.text == "a\n“b” -- c")
    }

    // MARK: M01

    @Test func toggleTaskIsOneUndoStepAndChangesOneCharacter() async throws {
        let app = try await AppHarness(["T.md": "👩‍👩‍👧\n- [ ] çay\n```\n- [ ] code\n```\n"])
        defer { app.tearDown() }
        await app.open("T.md")
        let text = app.editor.text as NSString
        app.editor.textView.setSelectedRange(NSRange(location: text.range(of: "çay").location, length: 0))
        app.press("l", .command)
        #expect(app.editor.text.contains("- [x] çay"))
        app.press("z", .command)
        #expect(app.editor.text == text as String)
        app.editor.textView.setSelectedRange(NSRange(location: text.range(of: "code").location, length: 0))
        #expect(!app.workspace.commands.run(.toggleTask))
    }

    @Test func styleShortcutsFormatTheTextAndLeaveTheExplorerClosed() async throws {
        let app = try await AppHarness(["A.md": "One word here"])
        defer { app.tearDown() }
        await app.open("A.md")
        app.editor.textView.setSelectedRange(NSRange(location: 4, length: 4))
        app.press("b", .command)
        #expect(app.editor.text == "One **word** here")
        #expect(!app.workspace.view.isExplorerVisible)
        app.press("z", .command)
        #expect(app.editor.text == "One word here")

        app.editor.textView.setSelectedRange(NSRange(location: 13, length: 0))
        app.type(" ")
        app.press("b", .command)
        app.type("bold")
        app.press("b", .command)
        app.type(" plain")
        #expect(app.editor.text == "One word here **bold** plain")
        app.type(" ")
        app.press("i", .command)
        app.type("slanted")
        app.press("i", .command)
        #expect(app.editor.text == "One word here **bold** plain *slanted*")
        app.press("s", [.command, .option])
        #expect(app.workspace.view.isExplorerVisible)
        #expect(app.editor.text == "One word here **bold** plain *slanted*")
    }

    @Test func linkCompletionInsertsAnUnambiguousTarget() async throws {
        let app = try await AppHarness(["A.md": "", "Work/Index.md": "", "Home/Index.md": "", "Plan.md": ""])
        defer { app.tearDown() }
        await app.open("A.md")
        app.type("[[Pla")
        #expect(app.editor.completion?.query == "Pla")
        app.pressReturn()
        #expect(app.editor.text == "[[Plan]]")
        app.type(" [[Work/In")
        app.pressReturn()
        #expect(app.editor.text == "[[Plan]] [[Work/Index]]")
        app.type("\n`[[Pl")
        #expect(app.editor.completion == nil)
        app.type("` [[Pl")
        #expect(app.editor.completion != nil)
        app.pressEscape()
        #expect(app.editor.completion == nil)
        #expect(app.editor.text.hasSuffix("[[Pl"))
    }

    @Test func followsLinksAndAsksWhenAmbiguousOrMissing() async throws {
        let app = try await AppHarness(["A.md": "x", "Work/Index.md": "w", "Home/Index.md": "h"])
        defer { app.tearDown() }
        await app.open("A.md")
        app.workspace.followLink("Work/Index")
        await app.wait { app.workspace.active?.path == path("Work/Index.md") }
        app.workspace.followLink("Index")
        #expect(app.overlay is PickerLayer)
        app.pressEscape()
        app.workspace.followLink("Nowhere")
        #expect(app.overlay is NewNoteSheet)
        app.pressEscape()
        #expect(try app.files().count == 3)
    }

    @Test func dailyNoteAsksForFoldersThenUsesTheTemplateOnce() async throws {
        let app = try await AppHarness(["Templates/Daily.md": "# {{title}} {{date}} {{other}}"])
        defer { app.tearDown() }
        app.preferences.dailyTemplate = path("Templates/Daily.md")
        app.press("d", [.command, .shift])
        await app.wait("question") { app.overlay is FormSheet }
        #expect(try app.files() == ["Templates/Daily.md"])
        app.pressReturn()
        await app.wait("note") { app.workspace.active != nil && app.workspace.active?.editor != nil }
        let day = DailyNote.path(for: app.workspace.now(), in: path("Daily"), format: .dashed)!
        #expect(app.workspace.active?.path == day)
        #expect(app.disk(day.string) == "# \(day.title) \(day.title) {{other}}")

        // A second visit opens the note and leaves its bytes alone.
        try Data("changed\r\n".utf8).write(to: app.vaultURL.appending(path: day.string))
        app.press("d", [.command, .shift])
        await app.wait("reload") { app.workspace.active?.editor?.text == "changed\n" }
        #expect(app.disk(day.string) == "changed\r\n")
    }

    // MARK: C01

    private let capture = Capture(title: "A [page]", url: "https://example.com/x", selection: "one\ntwo")
    private let expected = "> one\n> two\n\n[A \\[page\\]](https://example.com/x)"

    @Test func capturesInsertAtTheCursorInOneUndoStep() async throws {
        let app = try await AppHarness(["A.md": "before"])
        defer { app.tearDown() }
        await app.open("A.md")
        app.editor.textView.setSelectedRange(NSRange(location: 6, length: 0))
        app.workspace.showCapture(capture)
        try app.snapshot("sheet-capture")
        app.pressReturn()
        app.pressReturn()
        // The second Return lands in the editor and is a separate undo step.
        #expect(app.editor.text.hasPrefix("before\n\n" + expected))
        app.press("z", .command)
        app.press("z", .command)
        #expect(app.editor.text == "before")
    }

    @Test func capturesAppendToAnOpenUnsavedDailyNoteExactlyOnce() async throws {
        let app = try await AppHarness(["Other.md": "o"])
        defer { app.tearDown() }
        let day = DailyNote.path(for: app.workspace.now(), in: path("Daily"), format: .dashed)!
        try app.workspace.vault!.root.createFolders(to: path("Daily"))
        try app.workspace.vault!.root.create(day, contents: Data("start\n".utf8))
        await app.workspace.vault!.refresh()
        await app.open(day.string)
        app.editor.textView.setSelectedRange(NSRange(location: 6, length: 0))
        app.type("unsaved")

        app.workspace.showCapture(capture)
        let sheet = try #require(app.overlay as? CaptureSheet)
        sheet.onInsert?(.today, expected, "")
        await app.wait("append") { app.disk(day.string) == "start\nunsaved\n\n" + expected + "\n" }
        #expect(app.overlay == nil)
        app.press("z", .command)
        #expect(app.editor.text == "start\nunsaved")
    }

    @Test func capturesBecomeConceptNotesAndKeepTheSheetOnFailure() async throws {
        let app = try await AppHarness(["Concepts/Taken.md": "keep"])
        defer { app.tearDown() }
        app.workspace.showCapture(capture)
        let sheet = try #require(app.overlay as? CaptureSheet)
        #expect(sheet.destination == nil)
        sheet.onInsert?(.concept, expected, "Taken")
        try await Task.sleep(for: .milliseconds(150))
        #expect(app.overlay === sheet)
        #expect(app.disk("Concepts/Taken.md") == "keep")
        sheet.onInsert?(.concept, expected, "Fresh")
        await app.wait("concept") { app.disk("Concepts/Fresh.md") == expected + "\n" }
        await app.wait("opened") { app.workspace.active?.path == path("Concepts/Fresh.md") }
    }

    // MARK: Conflicts and recovery

    private func shell(_ script: String, in app: AppHarness) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.currentDirectoryURL = app.vaultURL
        try process.run()
        process.waitUntilExit()
    }

    @Test(arguments: ["printf theirs > A.md", "printf theirs > .t && mv .t A.md"])
    func anotherProcessReloadsACleanNoteAndConflictsWithADirtyOne(_ write: String) async throws {
        let app = try await AppHarness(["A.md": "base"])
        defer { app.tearDown() }
        await app.open("A.md")
        try await Task.sleep(for: .milliseconds(300))
        try shell(write, in: app)
        await app.wait("reload") { app.editor.text == "theirs" }

        app.type("mine ")
        try shell(write.replacingOccurrences(of: "theirs", with: "again"), in: app)
        await app.wait("conflict") { if case .conflict = app.workspace.active!.session!.state { true } else { false } }
        #expect(app.workspace.status.recovery == .resolveConflict)
        app.workspace.showConflict()
        try app.snapshot("sheet-conflict")
        app.pressReturn()
        await app.wait("both") { (try? app.files().count) == 2 && app.overlay == nil }
        let copy = try #require(try app.files().first { $0.contains("(local conflict ") })
        #expect(copy.wholeMatch(of: /A \(local conflict \d{8}-\d{6}\)\.md/) != nil)
        #expect(app.disk("A.md") == "again")
        #expect(app.disk(copy)?.contains("mine") == true)
        await app.wait("tabs") { app.workspace.notes.count == 2 }
    }

    @Test func followsANoteThatAnotherProcessRenamed() async throws {
        let app = try await AppHarness(["A.md": "text", "Sub/x.md": ""])
        defer { app.tearDown() }
        await app.open("A.md")
        try await Task.sleep(for: .milliseconds(300))
        try shell("mv A.md 'Sub/Renamed.md'", in: app)
        await app.wait("follow") { app.workspace.active?.path == path("Sub/Renamed.md") }
        app.type("new ")
        app.press("s", .command)
        await app.wait("save") { app.disk("Sub/Renamed.md")?.contains("new ") == true }
        #expect(app.disk("A.md") == nil)
    }

    @Test func quittingKeepsADraftWhenTheVaultIsGone() async throws {
        let app = try await AppHarness(["A.md": "base"])
        defer { app.tearDown() }
        await app.open("A.md")
        try FileManager.default.moveItem(at: app.vaultURL, to: app.folder.appending(path: "Away"))
        app.type("precious ")
        #expect(await app.workspace.prepareToQuit())
        #expect(app.recovery.allDrafts().map { String(decoding: $0.contents, as: UTF8.self) } == ["precious base"])
        #expect(!FileManager.default.fileExists(atPath: app.vaultURL.path))
        try FileManager.default.moveItem(at: app.folder.appending(path: "Away"), to: app.vaultURL)

        app.workspace.active?.session?.close()
        try await app.workspace.attach(VaultRoot(url: app.vaultURL))
        await app.wait("offer") { app.overlay is RecoverySheet }
        try app.snapshot("sheet-recovery")
    }

    @Test func quittingIsRefusedWhenNothingCouldBeKept() async throws {
        let app = try await AppHarness(["A.md": "base"])
        defer { app.tearDown() }
        await app.open("A.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: app.vaultURL.appending(path: "A.md").path)
        try FileManager.default.removeItem(at: app.folder.appending(path: "Recovery"))
        app.type("precious ")
        #expect(await app.workspace.prepareToQuit() == false)
        #expect(app.overlay is FormSheet)
        #expect(app.editor.text == "precious base")
    }

    // MARK: Shell

    @Test func aRefusedHotKeyKeepsTheOldOne() throws {
        let registrar = FakeRegistrar()
        registrar.refused = [7]
        let service = HotKeyService(registrar: registrar, isUsedBySystem: { $0.keyCode == 8 }, onPress: {})
        try service.bind(.standard)
        for code in [UInt32(7), 8] {
            #expect(throws: HotKeyService.Failure.self) { try service.bind(HotKey(keyCode: code, modifiers: 256)) }
            #expect(service.current == .standard)
            #expect(Array(registrar.active.values) == [.standard])
        }
        try service.bind(HotKey(keyCode: 9, modifiers: 256))
        #expect(registrar.active.count == 1)
        service.unbind()
        #expect(registrar.active.isEmpty)
    }

    @Test func placementSurvivesResolutionChangesAndStaysOnScreen() {
        let large = NSRect(x: 0, y: 0, width: 1_920, height: 1_080)
        let small = NSRect(x: 1_920, y: 40, width: 800, height: 500)
        #expect(PanelPlacement.initialFrame(in: large) == NSRect(x: 1_460, y: 520, width: 440, height: 540))
        let corner = PanelPlacement(frame: NSRect(x: 1_480, y: 540, width: 440, height: 540), in: large)
        #expect(corner.frame(in: large) == NSRect(x: 1_480, y: 540, width: 440, height: 540))
        #expect(small.contains(corner.frame(in: small)))
        #expect(corner.frame(in: small).maxX == small.maxX)
    }

    @Test func panelIsConfiguredToFloatWithoutActivating() async throws {
        let app = try await AppHarness()
        defer { app.tearDown() }
        #expect(app.panel.styleMask.contains(.nonactivatingPanel))
        #expect(app.panel.canBecomeKey && !app.panel.canBecomeMain)
        #expect(app.panel.level == .floating && !app.panel.hidesOnDeactivate)
        #expect(app.panel.collectionBehavior == [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications])
        app.press(",", .command)
        try app.snapshot("sheet-settings")
    }
}
}
