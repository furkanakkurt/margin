import Foundation
import Testing
@testable import MarginCore

/// A small disk image mounted at a temporary folder.
private final class Volume {
    let mountPoint: URL
    private let folder: URL
    private var isMounted = false

    init(format: String, megabytes: Int) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "margin-volume-" + UUID().uuidString)
        mountPoint = folder.appending(path: "Mounted", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        let image = folder.appending(path: "disk.dmg").path
        try Self.hdiutil("create", "-size", "\(megabytes)m", "-fs", format, "-volname", "MarginTest", "-layout", "NONE", image)
        try Self.hdiutil("attach", image, "-nobrowse", "-noautoopen", "-mountpoint", mountPoint.path)
        isMounted = true
    }

    func detach() throws {
        try Self.hdiutil("detach", mountPoint.path, "-force")
        isMounted = false
    }

    deinit {
        if isMounted { try? detach() }
        try? FileManager.default.removeItem(at: folder)
    }

    private static func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}

/// Real volumes that fail the way a user's disk would.
@Suite struct VolumeTests {
    @MainActor
    private func session(on root: VaultRoot, _ store: RecoveryStore, editor: FakeEditor) throws -> DocumentSession {
        let snapshot = try root.read(path("a.md"))
        let (text, format) = try NoteFormat.decode(snapshot.data)
        let session = DocumentSession(
            path: path("a.md"), note: LoadedNote(snapshot: snapshot, text: text, format: format), root: root,
            storage: NoteWorker(root: root, replacement: NoteReplacement(root: root, journal: store)),
            recovery: store, scheduler: ManualScheduler()
        )
        session.editor = editor
        return session
    }

    @MainActor
    @Test func aFullDiskKeepsTheNoteAndADraftThenRecovers() async throws {
        let sandbox = try Sandbox()
        let volume = try Volume(format: "APFS", megabytes: 8)
        let root = try VaultRoot(url: volume.mountPoint)
        let note = volume.mountPoint.appending(path: "a.md")
        try Data(text: "old").write(to: note)
        let editor = FakeEditor("old")
        let session = try session(on: root, sandbox.store, editor: editor)

        let filler = volume.mountPoint.appending(path: "filler")
        FileManager.default.createFile(atPath: filler.path, contents: nil)
        let handle = try FileHandle(forWritingTo: filler)
        for size in [65_536, 4_096] { while (try? handle.write(contentsOf: Data(count: size))) != nil {} }

        editor.text = String(repeating: "new text ", count: 20_000)
        session.noteEdited()
        #expect(await session.save() == false)
        #expect(session.state == .failed(.diskFull))
        #expect(session.isRecoverable)
        #expect(try Data(contentsOf: note) == Data(text: "old"))
        #expect(sandbox.store.allDrafts().map(\.contents) == [Data(text: editor.text)])

        try handle.close()
        try FileManager.default.removeItem(at: filler)
        #expect(await session.save())
        #expect(session.state == .clean)
        #expect(try Data(contentsOf: note) == Data(text: editor.text))
        #expect(try FileManager.default.contentsOfDirectory(atPath: volume.mountPoint.path).filter { $0.hasPrefix(".margin") }.isEmpty)
    }

    @MainActor
    @Test func aDisconnectedVolumeKeepsADraftAndWritesNothingInItsPlace() async throws {
        let sandbox = try Sandbox()
        let volume = try Volume(format: "APFS", megabytes: 8)
        let root = try VaultRoot(url: volume.mountPoint)
        try Data(text: "old").write(to: volume.mountPoint.appending(path: "a.md"))
        let editor = FakeEditor("old")
        let session = try session(on: root, sandbox.store, editor: editor)
        try volume.detach()

        editor.text = "new"
        session.noteEdited()
        #expect(await session.save() == false)
        #expect(session.state == .failed(.vaultUnavailable))
        #expect(sandbox.store.allDrafts().map(\.contents) == [Data(text: "new")])
        #expect(try FileManager.default.contentsOfDirectory(atPath: volume.mountPoint.path).isEmpty)
    }

    @Test(arguments: ["ExFAT", "HFS+"]) func aVolumeWithoutAtomicSwapIsRefusedAndLeftUntouched(_ format: String) throws {
        let sandbox = try Sandbox()
        let volume = try Volume(format: format, megabytes: 8)
        let root = try VaultRoot(url: volume.mountPoint)
        let note = volume.mountPoint.appending(path: "a.md")
        try Data(text: "old").write(to: note)
        #expect(sandbox.root.canReplaceSafely)
        #expect(!root.canReplaceSafely)
        let replacement = NoteReplacement(root: root, journal: sandbox.store)
        #expect(throws: VaultError.unsupportedVolume) {
            try replacement.replace(path("a.md"), base: Data(text: "old"), with: Data(text: "new"))
        }
        #expect(try Data(contentsOf: note) == Data(text: "old"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: volume.mountPoint.path).filter { $0.hasPrefix(".margin") }.isEmpty)
    }
}
