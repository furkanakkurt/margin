import Foundation
import Testing
@testable import MarginCore

@MainActor
@Suite struct SessionTests {
    @MainActor private struct Setup {
        let sandbox: Sandbox
        let session: DocumentSession
        let editor: FakeEditor
        let scheduler: ManualScheduler

        func type(_ text: String) {
            editor.text += text
            session.noteEdited()
        }

        var disk: String { (try? sandbox.text("Note.md")) ?? "<missing>" }
    }

    private func open(
        _ text: String = "base\n",
        atStage: @escaping @Sendable (TransactionStage) throws -> Void = { _ in }
    ) throws -> Setup {
        let sandbox = try Sandbox()
        try sandbox.write(text, to: "Note.md")
        let snapshot = try sandbox.root.read(path("Note.md"))
        let (decoded, format) = try NoteFormat.decode(snapshot.data)
        let scheduler = ManualScheduler()
        let session = DocumentSession(
            path: path("Note.md"),
            note: LoadedNote(snapshot: snapshot, text: decoded, format: format),
            root: sandbox.root,
            storage: NoteWorker(root: sandbox.root, replacement: sandbox.replacement(atStage)),
            recovery: sandbox.store,
            scheduler: scheduler
        )
        let editor = FakeEditor(decoded)
        session.editor = editor
        return Setup(sandbox: sandbox, session: session, editor: editor, scheduler: scheduler)
    }

    @Test func draftsAfter250MillisecondsAndSavesAfter500() async throws {
        let it = try open()
        it.type("a")
        #expect(it.session.state == .dirty)
        it.scheduler.advance(by: .milliseconds(249))
        #expect(it.sandbox.store.allDrafts().isEmpty)
        it.scheduler.advance(by: .milliseconds(1))
        await eventually { it.session.draftRevision == 1 }
        #expect(it.sandbox.store.allDrafts().map(\.contents) == [Data(text: "base\na")])
        #expect(it.disk == "base\n")

        it.scheduler.advance(by: .milliseconds(250))
        await eventually { it.session.state == .clean }
        #expect(it.disk == "base\na")
        await eventually { it.sandbox.store.allDrafts().isEmpty }
    }

    @Test func continuousTypingStillSavesEveryThreeSeconds() async throws {
        let it = try open()
        for _ in 0..<15 {
            it.type("x")
            it.scheduler.advance(by: .milliseconds(200))
        }
        await eventually { it.session.savedRevision > 0 }
        #expect(it.disk.contains("x"))
    }

    @Test func anEditDuringASaveStaysDirtyUntilItIsSavedToo() async throws {
        let gate = Gate()
        let it = try open { stage in
            if stage == .afterCheck { gate.pauseOnce() }
        }
        it.type("one ")
        let saving = Task { await it.session.save() }
        await eventually { gate.isPaused }
        it.type("two")
        #expect(it.session.state == .saving)
        gate.resume()
        #expect(await saving.value)
        #expect(it.session.state == .clean)
        #expect(it.disk == "base\none two")
    }

    @Test func provisionalTextIsNotSaved() async throws {
        let it = try open()
        it.type("か")
        it.editor.isComposing = true
        it.scheduler.advance(by: .seconds(4))
        #expect(await it.session.save() == false)
        #expect(it.disk == "base\n")
        it.editor.isComposing = false
        #expect(await it.session.save())
        #expect(it.disk == "base\nか")
    }

    @Test func aCleanNoteReloads() async throws {
        let it = try open()
        try it.sandbox.write("from Obsidian\r\n", to: "Note.md")
        await it.session.reconcile()
        #expect(it.editor.text == "from Obsidian\n")
        #expect(it.session.state == .clean)
        #expect(it.session.format.newline == .crlf)
        it.type("mine")
        #expect(await it.session.save())
        #expect(it.disk == "from Obsidian\r\nmine")
    }

    @Test func anUnchangedFileDoesNotReload() async throws {
        let it = try open()
        it.type("a")
        #expect(await it.session.save())
        await it.session.reconcile()
        #expect(it.editor.reloads == 0)
    }

    @Test func aDirtyNoteEntersConflictAndKeepsAllThreeVersions() async throws {
        let it = try open()
        it.type("mine")
        try it.sandbox.write("theirs", to: "Note.md")
        await it.session.reconcile()
        guard case .conflict(let disk) = it.session.state else { Issue.record("no conflict"); return }
        #expect(disk.data == Data(text: "theirs"))
        #expect(it.sandbox.store.allDrafts().map(\.contents) == [Data(text: "base\nmine")])
        #expect(it.sandbox.store.allVersions().map(\.contents) == [Data(text: "base\n")])

        it.type(" more")
        it.scheduler.advance(by: .seconds(10))
        #expect(await it.session.save() == false)
        #expect(it.disk == "theirs")
        await eventually { it.session.draftRevision == 2 }
        #expect(it.session.isRecoverable)

        try await it.session.useDiskVersion()
        #expect(it.editor.text == "theirs")
        #expect(it.session.state == .clean)
        #expect(it.sandbox.store.allVersions().contains { $0.kind == .discarded && $0.contents == Data(text: "base\nmine more") })
        #expect(it.sandbox.store.allDrafts().isEmpty)
    }

    @Test func theSameEditFromElsewhereIsNotAConflict() async throws {
        let it = try open()
        it.type("same")
        try it.sandbox.write("base\nsame", to: "Note.md")
        await it.session.reconcile()
        #expect(it.session.state == .clean)
        #expect(it.editor.reloads == 0)
    }

    @Test func aMissingNoteIsNotRecreatedAndResumesWhenItReturns() async throws {
        let it = try open()
        let file = it.sandbox.vaultURL.appending(path: "Note.md")
        try FileManager.default.removeItem(at: file)
        it.type("mine")
        #expect(await it.session.save() == false)
        #expect(it.session.state == .missing)
        #expect(it.disk == "<missing>")
        #expect(it.session.isRecoverable)

        try it.sandbox.write("base\n", to: "Moved.md")
        it.session.moved(to: path("Moved.md"))
        #expect(await it.session.save())
        #expect(try it.sandbox.text("Moved.md") == "base\nmine")
    }

    @Test func aFailedSaveKeepsADraftAndCanBeRetried() async throws {
        let failures = Counter(1)
        let it = try open { stage in
            if stage == .beforeSwap, failures.takeOne() { throw VaultError.diskFull }
        }
        it.type("mine")
        #expect(await it.session.save() == false)
        #expect(it.session.state == .failed(.diskFull))
        #expect(it.session.isRecoverable)
        #expect(it.disk == "base\n")
        #expect(await it.session.save())
        #expect(it.disk == "base\nmine")
    }

    @Test func anUnreadableExternalVersionIsNeverOverwritten() async throws {
        let it = try open()
        try it.sandbox.write("a\r\nb\n", to: "Note.md")
        await it.session.reconcile()
        guard case .conflict = it.session.state else { Issue.record("no conflict"); return }
        it.type("x")
        #expect(await it.session.save() == false)
        #expect(it.disk == "a\r\nb\n")
    }
}

/// Blocks one background transaction until the test lets it go.
private final class Gate: @unchecked Sendable {
    private let condition = NSCondition()
    private var paused = false
    private var released = false

    var isPaused: Bool { condition.withLock { paused } }

    func pauseOnce() {
        condition.withLock {
            guard !released else { return }
            paused = true
            while !released { condition.wait() }
        }
    }

    func resume() {
        condition.withLock {
            released = true
            condition.broadcast()
        }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var left: Int
    init(_ count: Int) { left = count }
    func takeOne() -> Bool {
        lock.withLock {
            defer { left -= 1 }
            return left > 0
        }
    }
}
