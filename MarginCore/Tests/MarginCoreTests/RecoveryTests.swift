import Foundation
import Testing
@testable import MarginCore

@Suite struct RecoveryTests {
    private let note = path("Note.md")

    private func draft(_ id: UUID = UUID(), revision: Int, _ text: String = "draft") -> Draft {
        Draft(id: id, vault: "v", vaultName: "Vault", path: note, revision: revision, saved: Date(),
              base: Digest(of: Data()), contents: Data(text: text))
    }

    @Test func retiresOnlyConfirmedRevisions() throws {
        let sandbox = try Sandbox()
        let id = UUID()
        try sandbox.store.save(draft(id, revision: 5))
        try sandbox.store.retireDraft(id, through: 4)
        #expect(sandbox.store.allDrafts().count == 1)
        try sandbox.store.retireDraft(id, through: 5)
        #expect(sandbox.store.allDrafts().isEmpty)
    }

    @Test func filesArePrivate() throws {
        let sandbox = try Sandbox()
        try sandbox.store.save(draft(revision: 1))
        let recovery = sandbox.folder.appending(path: "Recovery")
        for entry in try FileManager.default.subpathsOfDirectory(atPath: recovery.path) {
            let attributes = try FileManager.default.attributesOfItem(atPath: recovery.appending(path: entry).path)
            #expect((attributes[.posixPermissions] as! Int) & 0o077 == 0, "\(entry)")
        }
    }

    @Test func limitsHistoryButKeepsUnexpectedVersions() throws {
        let clock = Clock()
        var limits = RetentionLimits()
        limits.totalBytes = 20_000
        let sandbox = try Sandbox(limits: limits, now: { clock.now })
        let store = sandbox.store

        try store.retainUnexpected(Data(text: "other app"), of: note, vault: "v")
        for number in 0..<15 {
            clock.advance(1)
            try store.retainPrevious(Data(text: "\(number)"), of: note, vault: "v")
        }
        let kept = store.allVersions().filter { $0.kind == .previous }.map { String(decoding: $0.contents, as: UTF8.self) }
        #expect(kept == (5..<15).reversed().map(String.init))

        for number in 0..<4 {
            clock.advance(1)
            try store.retainPrevious(Data(count: 8_000), of: path("Big \(number).md"), vault: "v")
        }
        #expect(store.allVersions().filter { $0.kind == .previous }.reduce(0) { $0 + $1.contents.count } <= 20_000)

        clock.advance(8 * 24 * 60 * 60)
        try store.retainPrevious(Data(text: "new"), of: note, vault: "v")
        #expect(store.allVersions().map(\.kind) == [.previous, .unexpected])

        try store.clearHistory()
        #expect(store.allVersions().map(\.kind) == [.unexpected])
    }

    private final class Clock: @unchecked Sendable {
        private(set) var now = Date(timeIntervalSince1970: 1_800_000_000)
        func advance(_ seconds: TimeInterval) { now += seconds }
    }

    /// Runs a save in another process and kills it with SIGKILL at every stage.
    @Test(arguments: TransactionStage.allCases)
    func survivesAKilledProcess(_ stage: TransactionStage) throws {
        let sandbox = try Sandbox()
        try sandbox.write("base\n", to: "Note.md")
        let process = Process()
        process.executableURL = try labTool()
        process.arguments = [
            "crash-save", sandbox.vaultURL.path, sandbox.folder.appending(path: "Recovery").path, "Note.md", stage.rawValue,
        ]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationReason == .uncaughtSignal)
        #expect(process.terminationStatus == SIGKILL)

        let disk = try sandbox.text("Note.md")
        let wasSwapped = stage == .afterSwap || stage == .verifying
        #expect(disk == (wasSwapped ? "base\nlocal edit\n" : "base\n"))

        sandbox.store.removeLeftovers(in: sandbox.root)
        #expect(try sandbox.allEntries() == ["Note.md"])
        #expect(try sandbox.text("Note.md") == disk)
        #expect(sandbox.store.allDrafts().map(\.contents) == [Data(text: "base\nlocal edit\n")])
        #expect(!sandbox.store.allVersions().contains { $0.kind == .unexpected })
    }

    @Test func leftoverWithUnknownBytesIsRetainedBeforeCleanup() throws {
        let sandbox = try Sandbox()
        let record = TransactionRecord(
            id: "X", vault: sandbox.root.id, folder: .root, note: note,
            base: Digest(of: Data(text: "a")), candidate: Digest(of: Data(text: "b"))
        )
        try sandbox.store.begin(record)
        try sandbox.write("someone else's", to: ".margin-X.swap")
        try sandbox.write("unrelated", to: ".margin-Y.swap")
        sandbox.store.removeLeftovers(in: sandbox.root)
        #expect(try sandbox.allEntries() == [".margin-Y.swap"])
        #expect(sandbox.store.allVersions().map(\.contents) == [Data(text: "someone else's")])
    }

    private func labTool() throws -> URL {
        let bundle = Bundle.module.bundleURL.deletingLastPathComponent()
        let tool = bundle.appending(path: "margin-lab")
        try #require(FileManager.default.isExecutableFile(atPath: tool.path))
        return tool
    }
}
