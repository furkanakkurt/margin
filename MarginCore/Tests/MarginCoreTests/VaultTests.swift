import Foundation
import MarginFixtures
import Testing
@testable import MarginCore

@Suite struct VaultTests {
    @Test func listsOnlyVisibleNotesInNaturalOrder() throws {
        let sandbox = try Sandbox()
        for name in ["b10.md", "b9.md", "A.md", "Z/x.md", "Set 10/a.md", "Set 9/a.md", "UP.MD", "t.txt",
                     ".h.md", ".obsidian/a.md", "node_modules/a.md", "T.app/a.md", "v1.0/a.md"] {
            try sandbox.write("x", to: name)
        }
        let files = FileManager.default
        try files.createSymbolicLink(atPath: sandbox.vaultURL.appending(path: "l.md").path, withDestinationPath: "A.md")
        try files.createSymbolicLink(atPath: sandbox.vaultURL.appending(path: "ld").path, withDestinationPath: "Z")

        let listing = try sandbox.root.list()
        let top = listing.contents(of: .root)
        #expect(top.folders.map(\.name) == ["Set 9", "Set 10", "v1.0", "Z"])
        #expect(top.notes.map(\.name) == ["A.md", "b9.md", "b10.md", "UP.MD"])
        #expect(listing.notes.count == 8)
    }

    @Test func indexesTenThousandNotesWithoutReadingThem() throws {
        let sandbox = try Sandbox()
        try FixtureVault.create(at: sandbox.vaultURL, notes: 10_000)
        for case let file as String in FileManager.default.enumerator(atPath: sandbox.vaultURL.path)! where file.hasSuffix(".md") {
            chmod(sandbox.vaultURL.appending(path: file).path, 0)
        }
        let listing = try sandbox.root.list()
        #expect(listing.notes.count == 10_001)
        #expect(!listing.folders.contains { $0.string.hasPrefix("Linked") || $0.string.hasPrefix("Tool") })
        let search = PathSearch(paths: listing.notes.map(\.path))
        #expect(search.matches(for: "upper").first == path("UPPER.MD"))
        #expect(search.matches(for: "note 9999").first?.name == "Note 9999.md")
        let repeated = search.matches(for: "index 1")
        #expect(repeated.count == 50)
        #expect(repeated.first?.name == "Index 1.md")
    }

    @Test func findsAMovedNoteByIdentity() throws {
        let sandbox = try Sandbox()
        try sandbox.write("x", to: "a.md")
        let identity = try sandbox.root.read(path("a.md")).identity
        try sandbox.write("y", to: "New/keep.md")
        try FileManager.default.moveItem(
            at: sandbox.vaultURL.appending(path: "a.md"), to: sandbox.vaultURL.appending(path: "New/b.md")
        )
        #expect(try sandbox.root.list().note(withInode: identity.inode) == path("New/b.md"))
    }

    @Test func ranksExactThenPrefixThenSubstringThenSubsequence() {
        let search = PathSearch(paths: ["x/replan.md", "plan b.md", "Plan.md", "p-l-a-n.md", "z/plan.md", "other.md"].map(path))
        #expect(search.matches(for: "PLAN").map(\.string) == ["Plan.md", "z/plan.md", "plan b.md", "x/replan.md", "p-l-a-n.md"])
        #expect(search.matches(for: "plan", recent: [path("z/plan.md")]).first == path("z/plan.md"))
        #expect(search.matches(for: "", recent: [path("other.md")]).first == path("other.md"))
        #expect(search.matches(for: "z/pl").map(\.string) == ["z/plan.md"])
        #expect(search.matches(for: "nothing here").isEmpty)
    }

    @Test(arguments: [("istanbul", "İstanbul.md"), ("calisma", "çalışma.md"), ("CAFE", "Cafe\u{301}.md"), ("ısı", "isi.md")])
    func ignoresCaseAndAccents(_ query: String, _ file: String) {
        #expect(PathSearch(paths: [path(file)]).matches(for: query) == [path(file)])
    }

    @Test func limitsResultsTo50() {
        let search = PathSearch(paths: (0..<200).map { path("n\($0).md") })
        #expect(search.matches(for: "n").map(\.string) == (0..<50).map { "n\($0).md" })
    }

    @Test func reportsChangesByOtherPrograms() async throws {
        let sandbox = try Sandbox()
        try sandbox.write("x", to: "a.md")
        try await Task.sleep(for: .milliseconds(300))
        let (changes, continuation) = AsyncStream.makeStream(of: VaultWatcher.Change.self)
        let watcher = VaultWatcher(root: sandbox.root, latency: 0.05) { continuation.yield($0) }
        defer { watcher?.stop() }
        try await Task.sleep(for: .milliseconds(200))

        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "echo new > \"$0/New note.md\"; echo hidden > \"$0/.x.md\"", sandbox.root.url.path]
        try shell.run()
        shell.waitUntilExit()

        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            continuation.finish()
        }
        var seen: Set<VaultPath> = []
        for await change in changes {
            seen.formUnion(change.paths)
            if seen.contains(path("New note.md")) { break }
        }
        timeout.cancel()
        #expect(seen.contains(path("New note.md")))
        #expect(!seen.contains(path(".x.md")))
    }

    @Test func dailyPathsUseTheLocalGregorianDay() {
        let moment = Date(timeIntervalSince1970: 1_798_149_540) // 2026-12-24 21:59:00 UTC
        let istanbul = TimeZone(identifier: "Europe/Istanbul")!
        let utc = TimeZone(identifier: "UTC")!
        let folder = path("Daily")
        #expect(DailyNote.path(for: moment, in: folder, format: .dashed, timeZone: istanbul) == path("Daily/2026-12-25.md"))
        #expect(DailyNote.path(for: moment, in: folder, format: .dashed, timeZone: utc) == path("Daily/2026-12-24.md"))
        #expect(DailyNote.path(for: moment, in: .root, format: .compact, timeZone: utc) == path("20261224.md"))
        #expect(DailyNote.path(for: moment, in: folder, format: .nested, timeZone: utc) == path("Daily/2026/12/24.md"))
    }

    @Test func midnightStartsANewDailyNote() {
        let zone = TimeZone(identifier: "Europe/Istanbul")!
        let midnight = Date(timeIntervalSince1970: 1_798_146_000)
        let before = DailyNote.path(for: midnight.addingTimeInterval(-1), in: .root, format: .dashed, timeZone: zone)
        let after = DailyNote.path(for: midnight, in: .root, format: .dashed, timeZone: zone)
        #expect(before == path("2026-12-24.md"))
        #expect(after == path("2026-12-25.md"))
    }

    @Test func templatesExpandKnownTokensOnce() {
        let zone = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 1_798_145_940)
        let result = NoteTemplate.expand("{{title}} {{date}} {{time}} {{other}} {{ {{{date}}}", title: "{{date}}", date: date, timeZone: zone)
        #expect(result == "{{date}} 2026-12-24 20:59 {{other}} {{ {2026-12-24}")
    }
}
