import Foundation
import Testing
@testable import MarginCore

@Suite struct ReplacementTests {
    private let base = Data(text: "base\n")
    private let local = Data(text: "base\nlocal\n")
    private let external = Data(text: "external\n")

    private func vault() throws -> Sandbox {
        let sandbox = try Sandbox()
        try sandbox.write(base, to: "Folder/Note.md")
        return sandbox
    }

    private let note = path("Folder/Note.md")

    @Test func savesAndLeavesNothingBehind() throws {
        let sandbox = try vault()
        let before = try sandbox.allEntries()
        let outcome = try sandbox.replacement().replace(note, base: base, with: local)
        guard case .saved(let identity) = outcome else { Issue.record("\(outcome)"); return }
        #expect(try sandbox.bytes("Folder/Note.md") == local)
        #expect(try sandbox.root.read(note).identity == identity)
        #expect(try sandbox.allEntries() == before)
        #expect(sandbox.store.allVersions().map(\.contents) == [base])
    }

    @Test func keepsPermissionsCreationDateAndExtendedAttributes() throws {
        let sandbox = try vault()
        let file = sandbox.vaultURL.appending(path: "Folder/Note.md").path
        #expect(chmod(file, 0o640) == 0)
        #expect(setxattr(file, "local.margin.test", "tag", 3, 0, 0) == 0)
        let created = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.creationDate: created, .modificationDate: created], ofItemAtPath: file)

        _ = try sandbox.replacement().replace(note, base: base, with: local)

        let attributes = try FileManager.default.attributesOfItem(atPath: file)
        #expect(attributes[.posixPermissions] as? Int == 0o640)
        #expect(attributes[.creationDate] as? Date == created)
        #expect((attributes[.modificationDate] as! Date).timeIntervalSinceNow > -60)
        #expect(getxattr(file, "local.margin.test", nil, 0, 0, 0) == 3)
    }

    @Test func acknowledgesWithoutWritingWhenDiskAlreadyMatches() throws {
        let sandbox = try vault()
        try sandbox.write(local, to: "Folder/Note.md")
        let inode = try sandbox.root.read(note).identity
        #expect(try sandbox.replacement().replace(note, base: base, with: local) == .saved(inode))
        #expect(sandbox.store.allVersions().isEmpty)
    }

    @Test func stopsAtAnExternalChange() throws {
        let sandbox = try vault()
        try sandbox.write(external, to: "Folder/Note.md")
        guard case .conflict(let disk) = try sandbox.replacement().replace(note, base: base, with: local) else {
            Issue.record("expected a conflict"); return
        }
        #expect(disk.data == external)
        #expect(try sandbox.bytes("Folder/Note.md") == external)
    }

    /// A second writer strikes at each boundary, once in place and once by atomic replacement. Whatever the timing,
    /// its bytes must survive on disk or in recovery, and a save may only be reported when the disk agrees.
    @Test(arguments: TransactionStage.allCases, [false, true])
    func neverLosesACompetingWrite(_ stage: TransactionStage, atomically: Bool) throws {
        let sandbox = try vault()
        let file = sandbox.vaultURL.appending(path: "Folder/Note.md")
        let external = external
        let replacement = sandbox.replacement { reached in
            guard reached == stage else { return }
            try external.write(to: file, options: atomically ? .atomic : [])
        }
        let outcome = try replacement.replace(note, base: base, with: local)

        let disk = try sandbox.bytes("Folder/Note.md")
        #expect(disk == external)
        guard case .conflict(let seen) = outcome else { Issue.record("\(stage): \(outcome)"); return }
        #expect(seen.data == external)
        #expect(try sandbox.allEntries() == ["Folder", "Folder/Note.md"])
    }

    @Test(arguments: TransactionStage.allCases)
    func neverRecreatesADeletedNote(_ stage: TransactionStage) throws {
        let sandbox = try vault()
        let file = sandbox.vaultURL.appending(path: "Folder/Note.md")
        let replacement = sandbox.replacement { reached in
            if reached == stage { try FileManager.default.removeItem(at: file) }
        }
        #expect(try replacement.replace(note, base: base, with: local) == .missing)
        #expect(try sandbox.allEntries() == ["Folder"])
    }

    @Test(arguments: TransactionStage.allCases)
    func aFailureNeverDamagesTheNote(_ stage: TransactionStage) throws {
        let sandbox = try vault()
        let replacement = sandbox.replacement { reached in
            if reached == stage { throw VaultError.diskFull }
        }
        #expect(throws: VaultError.diskFull) { try replacement.replace(note, base: base, with: local) }
        let disk = try sandbox.bytes("Folder/Note.md")
        #expect(disk == base || disk == local)

        sandbox.store.removeLeftovers(in: sandbox.root)
        #expect(try sandbox.allEntries() == ["Folder", "Folder/Note.md"])
        guard case .saved = try sandbox.replacement().replace(note, base: base, with: local) else {
            Issue.record("retry failed"); return
        }
    }

    @Test func aFailedBackupBlocksTheWrite() throws {
        struct FailingJournal: TransactionJournal {
            func retainPrevious(_ data: Data, of path: VaultPath, vault: String) throws { throw VaultError.diskFull }
            func retainUnexpected(_ data: Data, of path: VaultPath, vault: String) throws {}
            func begin(_ record: TransactionRecord) throws {}
            func finish(_ id: String) {}
        }
        let sandbox = try vault()
        let replacement = NoteReplacement(root: sandbox.root, journal: FailingJournal())
        #expect(throws: VaultError.diskFull) { try replacement.replace(note, base: base, with: local) }
        #expect(try sandbox.bytes("Folder/Note.md") == base)
    }

    @Test func refusesLinksAndReadOnlyFiles() throws {
        let sandbox = try vault()
        let outside = sandbox.folder.appending(path: "outside.md")
        try base.write(to: outside)
        let files = FileManager.default
        try files.createSymbolicLink(at: sandbox.vaultURL.appending(path: "link.md"), withDestinationURL: outside)
        #expect(throws: VaultError.symbolicLink) {
            try sandbox.replacement().replace(path("link.md"), base: base, with: local)
        }
        try files.linkItem(at: outside, to: sandbox.vaultURL.appending(path: "hard.md"))
        #expect(throws: VaultError.multipleLinks) {
            try sandbox.replacement().replace(path("hard.md"), base: base, with: local)
        }
        #expect(try Data(contentsOf: outside) == base)

        try files.setAttributes([.posixPermissions: 0o444], ofItemAtPath: sandbox.vaultURL.appending(path: "Folder/Note.md").path)
        #expect(throws: VaultError.permissionDenied) {
            try sandbox.replacement().replace(note, base: base, with: local)
        }
    }

    @Test func aFolderSwappedForALinkCannotRedirectAWrite() throws {
        let sandbox = try vault()
        let files = FileManager.default
        let outside = sandbox.folder.appending(path: "Outside")
        try files.createDirectory(at: outside, withIntermediateDirectories: true)
        try base.write(to: outside.appending(path: "Note.md"))
        try files.removeItem(at: sandbox.vaultURL.appending(path: "Folder"))
        try files.createSymbolicLink(at: sandbox.vaultURL.appending(path: "Folder"), withDestinationURL: outside)

        #expect(try sandbox.replacement().replace(note, base: base, with: local) == .missing)
        #expect(throws: (any Error).self) { try sandbox.root.create(path("Folder/New.md"), contents: local) }
        #expect(try files.contentsOfDirectory(atPath: outside.path) == ["Note.md"])
        #expect(try Data(contentsOf: outside.appending(path: "Note.md")) == base)
    }

    @Test func aReplacedRootCountsAsUnavailable() throws {
        let sandbox = try vault()
        let files = FileManager.default
        try files.moveItem(at: sandbox.vaultURL, to: sandbox.folder.appending(path: "Moved"))
        try files.createDirectory(at: sandbox.vaultURL.appending(path: "Folder"), withIntermediateDirectories: true)
        try base.write(to: sandbox.vaultURL.appending(path: "Folder/Note.md"))
        #expect(throws: VaultError.vaultUnavailable) {
            try sandbox.replacement().replace(note, base: base, with: local)
        }
    }

    @Test func onlyOneConcurrentCreateWins() async throws {
        let sandbox = try Sandbox()
        let root = sandbox.root
        let wins = await withTaskGroup(of: Bool.self) { group in
            for number in 0..<20 {
                group.addTask {
                    (try? await root.run { try $0.create(path("Daily.md"), contents: Data(text: "\(number)")) }) != nil
                }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(wins == 1)
        #expect(try sandbox.allEntries() == ["Daily.md"])
    }

    @Test func creationFollowsTheVolumesNameRules() throws {
        let sandbox = try Sandbox()
        try sandbox.write("x", to: "Caf\u{E9}.md")
        #expect(try sandbox.root.exists(path("CAFE\u{301}.md")))
        #expect(throws: VaultError.alreadyExists) { try sandbox.root.create(path("cafe\u{301}.md"), contents: Data()) }
        let free = NoteName.numbered("Café.md") { (try? sandbox.root.exists(path($0))) ?? true }
        #expect(free == "Café 1.md")
    }
}
