import Foundation
import Testing
@testable import MarginCore

@Suite struct MarkdownTests {
    private func styles(_ line: String, _ state: MarkdownSyntax.LineState = .text) -> [String] {
        let units = Array(line.utf16)
        return MarkdownSyntax.spans(in: units, from: state)
            .filter { $0.style != .delimiter }
            .map { "\($0.style): \(String(decoding: units[$0.range], as: UTF16.self))" }
    }

    @Test func highlightsInlineSyntax() {
        #expect(styles("## Title") == ["heading(level: 2): ## Title"])
        #expect(styles("#tag") == [])
        #expect(styles("a **b *c* d** e") == ["bold: **b *c* d**", "italic: *c*"])
        #expect(styles("snake_case_name _x_") == ["italic: _x_"])
        #expect(styles("ş_ğ_ü") == [])
        #expect(styles("2 * 3 * 4") == [])
        #expect(styles("`a *b*` ``c`d``") == ["code: `a *b*`", "code: ``c`d``"])
        #expect(styles("[[A|b]] [t](u_(1)) ~~x~~") == ["wikilink: [[A|b]]", "link: [t]", "url: (u_(1))", "strikethrough: ~~x~~"])
        #expect(styles("\\*no\\* \\[[x") == [])
        #expect(styles("> quote") == ["quote: > quote"])
        #expect(styles("- [x] done 👩‍👩‍👧 **ş**") == ["listMarker: -", "taskMarker(isDone: true): [x]", "bold: **ş**"])
        #expect(styles("see https://a.b/c_d_e now") == ["url: https://a.b/c_d_e"])
    }

    @Test func tracksFencesAndFrontmatter() {
        let text = "---\na: 1\n---\n```js\n# no\n~~~\n```\n# yes\n~~~~\n~~~\n~~~~\nend"
        let map = LineMap(text as NSString)
        var offset = 0
        let code = text.components(separatedBy: "\n").map { line in
            defer { offset += line.utf16.count + 1 }
            return MarkdownSyntax.isCodeLine(Array(line.utf16), from: map.state(at: offset))
        }
        #expect(code == [true, true, true, true, true, true, true, false, true, true, true, false])
    }

    @Test func findsIndentedFences() {
        func edges(_ text: String) -> [Int] {
            let map = LineMap(text as NSString)
            var offset = 0
            return text.components(separatedBy: "\n").map { line in
                defer { offset += line.utf16.count + 1 }
                return MarkdownSyntax.codeBlockEdges(of: Array(line.utf16), from: map.state(at: offset))?.rawValue ?? -1
            }
        }
        #expect(edges("- a\n\t```js\n\tb\n\n\t```\nc") == [-1, 1, 0, 0, 2, -1])
        #expect(edges("1. a\n        ~~~\nb\n  ~~~\nc") == [-1, 1, 0, 2, -1])
        #expect(edges("```\na") == [1, 0])
        #expect(edges("---\na: 1\n---\na ``` b\n```a`") == [-1, -1, -1, -1, -1])
    }

    /// Random edits must leave the incremental map equal to one built from scratch.
    @Test func incrementalUpdatesMatchAFullScan() {
        var random = SeededGenerator(seed: 42)
        let pieces = ["```\n", "\t```\n", "~~~", "\n", "text", "---\n", "\n\n", "`", "İ👩‍👧", "# h\n", ""]
        for _ in 0..<300 {
            let text = NSMutableString(string: (0..<8).map { _ in pieces.randomElement(using: &random)! }.joined())
            var map = LineMap(text)
            for _ in 0..<20 {
                let start = Int.random(in: 0...text.length, using: &random)
                let length = Int.random(in: 0...min(6, text.length - start), using: &random)
                let insertion = pieces.randomElement(using: &random)!
                let before = map
                text.replaceCharacters(in: NSRange(location: start, length: length), with: insertion)
                let added = insertion.utf16.count
                let changed = map.update(text, edited: NSRange(location: start, length: added), delta: added - length)
                guard map == LineMap(text) else {
                    Issue.record("diverged at \(start),\(length) + \(insertion.debugDescription) in \(text)")
                    return
                }
                if let changed { #expect(NSMaxRange(changed) <= text.length) }
                _ = before
            }
        }
    }

    @Test func toggleChangesOneCharacter() throws {
        let text = "👩‍👩‍👧 İ\n- [ ] çay\n  1. [X] x\n- plain\n```\n- [ ] code\n```" as NSString
        let lines = LineMap(text)
        func toggle(_ needle: String) -> TextEdit? {
            MarkdownEditing.toggleTask(in: text, at: text.range(of: needle).location, lines: lines, selection: NSRange())
        }
        let first = try #require(toggle("çay"))
        #expect(text.replacingCharacters(in: first.range, with: first.replacement).contains("- [x] çay"))
        let second = try #require(toggle("X] x"))
        #expect(second.replacement == " " && second.range.length == 1)
        #expect(toggle("plain") == nil)
        #expect(toggle("code") == nil)
        #expect(toggle("İ") == nil)
    }

    @Test(arguments: [
        ("- a|", "- a\n- |"), ("  * a|b", "  * a\n  * |b"), ("9. x|", "9. x\n10. |"), ("- [x] a|", "- [x] a\n- [ ] |"),
        ("- |", "|"), ("- [ ] |", "|"), ("text\n1) |", "text\n|"),
    ])
    func continuesLists(_ before: String, _ after: String) throws {
        #expect(try applyReturn(before) == after)
    }

    @Test(arguments: ["text|", "|- a", "-|", "```\n- a|", "-- a|"])
    func leavesOtherLinesAlone(_ text: String) throws {
        #expect(try applyReturn(text) == nil)
    }

    private func applyReturn(_ marked: String) throws -> String? {
        let cursor = (marked as NSString).range(of: "|").location
        let text = marked.replacingOccurrences(of: "|", with: "") as NSString
        guard let edit = MarkdownEditing.newline(
            in: text, selection: NSRange(location: cursor, length: 0), lines: LineMap(text)
        ) else { return nil }
        let result = NSMutableString(string: text.replacingCharacters(in: edit.range, with: edit.replacement))
        result.insert("|", at: edit.selection.location)
        return result as String
    }

    // MARK: Levels

    /// `‹` and `›` mark a selection, `|` marks the cursor.
    @Test(arguments: [
        ("- a|", "\t- a|", "{}"), ("|- a", "\t|- a", "{}"), ("- |", "\t- |", "{}"), ("1. a|b", "\t1. a|b", "{}"),
        ("- [ ] a|", "\t- [ ] a|", "{}"), ("\t- 👧|", "\t\t- 👧|", "{}"), ("a\n- b|\nc", "a\n\t- b|\nc", "{}"),
        ("- ‹a\n  - b›\n- c", "\t- ‹a\n\t  - b›\n- c", "{}"), ("- ‹a\n›- b", "\t- ‹a\n›- b", "{}"),
        ("- ‹a\ntext\n- b›", "\t- ‹a\n\ttext\n\t- b›", "{}"),
        ("- a|", "    - a|", #"{"useTab":false,"tabSize":2}"#),
    ])
    func tabMovesItemsDeeper(_ before: String, _ after: String, _ settings: String) throws {
        #expect(try changeLevel(.deeper, before, settings) == after)
    }

    @Test(arguments: [
        ("\t- a|", "- a|", "{}"), ("- a|", "- a|", "{}"), ("\t|- a", "|- a", "{}"), ("a\n|\t- b", "a\n|- b", "{}"),
        ("  - a|", "- a|", "{}"), ("      - a|", "\t\t- a|", #"{"tabSize":2}"#), ("      - a|", "  - a|", "{}"),
        ("\t\t- a|", "    - a|", #"{"useTab":false}"#), ("\t- ‹a\n\t\t- b›\nc", "- ‹a\n\t- b›\nc", "{}"),
    ])
    func shiftTabMovesItemsBack(_ before: String, _ after: String, _ settings: String) throws {
        #expect(try changeLevel(.shallower, before, settings) == after)
    }

    @Test(arguments: ["text|", "|", "```\n- a|", "- a\n|", "-a|"])
    func tabLeavesOtherLinesAlone(_ text: String) throws {
        #expect(try changeLevel(.deeper, text, "{}") == nil)
    }

    private func changeLevel(_ change: LevelChange, _ marked: String, _ settings: String) throws -> String? {
        let plain = marked.replacing(/[‹›|]/, with: "") as NSString
        let marks = marked as NSString
        let isCursor = !marked.contains("‹")
        let start = marks.range(of: isCursor ? "|" : "‹").location
        let length = isCursor ? 0 : marks.range(of: "›").location - start - 1
        guard let edit = MarkdownEditing.changeLevel(
            change, in: plain, selection: NSRange(location: start, length: length), lines: LineMap(plain),
            indentation: Indentation(settings: Data(settings.utf8))
        ) else { return nil }
        let result = NSMutableString(string: plain.replacingCharacters(in: edit.range, with: edit.replacement))
        if isCursor {
            #expect(edit.selection.length == 0)
            result.insert("|", at: edit.selection.location)
        } else {
            result.insert("›", at: NSMaxRange(edit.selection))
            result.insert("‹", at: edit.selection.location)
        }
        return result as String
    }

    // MARK: Bold

    /// `‹` and `›` mark a selection, `|` marks the cursor.
    @Test(arguments: [
        ("a ‹word› b", "a **‹word›** b"), ("a **‹word›** b", "a ‹word› b"), ("a ‹**word**› b", "a ‹word› b"),
        ("a wo|rd b", "a **wo|rd** b"), ("a **wo|rd** b", "a wo|rd b"), ("çal|ışma", "**çal|ışma**"), ("__wo|rd__", "wo|rd"), ("***wo|rd***", "*wo|rd*"),
        ("a | b", "a **|** b"), ("|", "**|**"), ("**|**", "|"), ("- |", "- **|**"),
        ("**word|**", "**word**|"), ("**two words |**", "**two words** |"),
        ("‹ word ›", "‹ **word** ›"), ("‹a **b** c›", "**‹a b c›**"), ("**a‹b** c›", "**a‹b c›**"),
        ("‹- one\n  - two\n\n# three›", "‹- **one**\n  - **two**\n\n# **three›**"),
        ("‹- **one**\n- **two**›", "‹- one\n- two›"), ("‹**one**\ntwo›", "‹**one**\n**two›**"),
        ("- [ ] ta|sk", "- [ ] **ta|sk**"), ("> qu|ote", "> **qu|ote**"),
        ("see [[Deep W|ork]] x", "see **[[Deep W|ork]]** x"), ("[a li|nk](https://x.y)", "**[a li|nk](https://x.y)**"), ("`co|de`", "**`co|de`**"),
        ("👧 ‹👩‍👩‍👧 x›", "👧 **‹👩‍👩‍👧 x›**"), ("```\nco|de\n```", nil), ("‹  ›", nil),
    ] as [(String, String?)])
    func togglesBold(_ before: String, _ after: String?) {
        #expect(toggled(.bold, before) == after)
    }

    @Test(arguments: [
        ("a wo|rd b", "a *wo|rd* b"), ("a *wo|rd* b", "a wo|rd b"), ("_wo|rd_", "wo|rd"), ("‹a *b* c›", "*‹a b c›*"),
        ("**wo|rd**", "***wo|rd***"), ("***wo|rd***", "**wo|rd**"), ("‹**word**›", "*‹**word**›*"),
        ("**a ‹b›**", "**a *‹b›***"), ("**a *‹b›***", "**a ‹b›**"), ("**‹a› b**", "***‹a›* b**"), ("***‹a›* b**", "**‹a› b**"),
        ("**a‹b** c›", "***a‹b** c›*"),
        ("|", "*|*"), ("*|*", "|"), ("*word|*", "*word*|"), ("*word |*", "*word* |"), ("* it|em", "* *it|em*"), ("2 * 3 |", "2 * 3 *|*"),
        ("**|**", "***|***"), ("***|***", "**|**"), ("**a |**", "**a *|***"), ("**a *|***", "**a |**"),
        ("**a *b|***", "**a *b*|**"), ("***a|***", "***a*|**"), ("*a **b**|*", "*a **b***|"),
        ("`x` | ", "`x` *|* "), ("```\n|\n```", nil),
    ] as [(String, String?)])
    func togglesItalic(_ before: String, _ after: String?) {
        #expect(toggled(.italic, before) == after)
    }

    @Test(arguments: [
        ("*wo|rd*", "***wo|rd***"), ("**a *b*|**", "**a *b***|"), ("**a *b |***", "**a *b*** |"), ("*a **b|***", "*a **b**|*"), ("***|***", "*|*"),
    ])
    func togglesBoldAroundItalic(_ before: String, _ after: String) {
        #expect(toggled(.bold, before) == after)
    }

    @Test(arguments: [
        ("**a *b***", ["**a *b***"], ["*b*"]), ("***a* b**", ["***a* b**"], ["*a*"]), ("***a** b*", ["**a**"], ["***a** b*"]),
        ("*a **b***", ["**b**"], ["*a **b***"]), ("**a *b* c**", ["**a *b* c**"], ["*b*"]), ("**a *b**", ["**a *b**"], []),
        ("***a***", ["***a***"], ["***a***"]), ("**a** *b* **c**", ["**a**", "**c**"], ["*b*"]), ("2 * 3 * 4", [], []),
    ] as [(String, [String], [String])])
    func highlightsNestedEmphasis(_ line: String, _ bold: [String], _ italic: [String]) {
        let units = Array(line.utf16)
        let spans = MarkdownSyntax.spans(in: units, from: .text)
        func texts(_ style: MarkdownSyntax.Style) -> [String] {
            spans.filter { $0.style == style }.map { String(decoding: units[$0.range], as: UTF16.self) }
        }
        #expect(texts(.bold) == bold)
        #expect(texts(.italic) == italic)
    }

    private func toggled(_ emphasis: Emphasis, _ input: String) -> String? {
        let marks = CharacterSet(charactersIn: "‹›|")
        let positions = input.utf16.enumerated().filter { [0x2039, 0x203A, 0x7C].contains($0.element) }.map(\.offset)
        let start = positions[0]
        let end = positions.count > 1 ? positions[1] - 1 : start
        let text = input.components(separatedBy: marks).joined() as NSString
        guard let edit = MarkdownEditing.toggle(
            emphasis, in: text, selection: NSRange(location: start, length: end - start), lines: LineMap(text)
        ) else { return nil }
        let result = NSMutableString(string: text.replacingCharacters(in: edit.range, with: edit.replacement))
        if edit.selection.length == 0 {
            result.insert("|", at: edit.selection.location)
        } else {
            result.insert("›", at: NSMaxRange(edit.selection))
            result.insert("‹", at: edit.selection.location)
        }
        return result as String
    }

    // MARK: Wikilinks

    private let listing = VaultListing(
        notes: ["Plan.md", "Work/Index.md", "Home/Index.md", "Çalışma.md"].map { VaultEntry(path: path($0), inode: 0) },
        folders: [path("Work"), path("Home")]
    )

    @Test func writesTheShortestUniqueTarget() {
        #expect(WikiLink.target(for: path("Plan.md"), in: listing) == "Plan")
        #expect(WikiLink.target(for: path("Work/Index.md"), in: listing) == "Work/Index")
    }

    @Test func resolvesTargets() {
        #expect(WikiLink.resolve("plan", in: listing) == .note(path("Plan.md")))
        #expect(WikiLink.resolve("home/index", in: listing) == .note(path("Home/Index.md")))
        #expect(WikiLink.resolve("Index", in: listing) == .ambiguous([path("Work/Index.md"), path("Home/Index.md")]))
        #expect(WikiLink.resolve("çalışma", in: listing) == .note(path("Çalışma.md")))
        #expect(WikiLink.resolve("None", in: listing) == .missing)
    }

    @Test(arguments: [
        ("see [[Pl|", "Pl", "Pl", false), ("[[|", "", "", false), ("[[Pl|an]]", "Pl", "Plan", true),
        ("[[Pl|an¦alias]]", "Pl", "Plan", true), ("[[Pl|an#Head]] x", "Pl", "Plan", true), ("👧 [[İş|", "İş", "İş", false),
        ("[[Pl| then [[Other]]", "Pl", "Pl", false),
    ])
    func completesUnfinishedLinks(_ marked: String, _ query: String, _ replaced: String, _ isClosed: Bool) throws {
        let cursor = (marked as NSString).range(of: "|").location
        let line = marked.replacingOccurrences(of: "|", with: "").replacingOccurrences(of: "¦", with: "|")
        let completion = try #require(WikiLink.completion(in: line, lineStart: 0, cursor: cursor))
        #expect(completion.query == query)
        #expect((line as NSString).substring(with: completion.range) == replaced)
        #expect(completion.isClosed == isClosed)
    }

    @Test(arguments: ["[x|", "[[Plan]] |", "[[Plan¦al|", "[[Plan#he|", "`[[Pl|", "text|"])
    func offersNoCompletionElsewhere(_ marked: String) {
        let cursor = (marked as NSString).range(of: "|").location
        let line = marked.replacingOccurrences(of: "|", with: "").replacingOccurrences(of: "¦", with: "|")
        #expect(WikiLink.completion(in: line, lineStart: 0, cursor: cursor) == nil)
    }

    @Test func findsTheLinkUnderTheCursor() {
        let line = "a [[Work/Index#Top|see]] b"
        #expect(WikiLink.link(in: line, lineStart: 10, at: 15)?.target == "Work/Index")
        #expect(WikiLink.link(in: line, lineStart: 10, at: 11) == nil)
        #expect(WikiLink.link(in: "`[[x]]`", lineStart: 0, at: 3) == nil)
    }

    @Test func encodesObsidianPaths() throws {
        let file = URL(fileURLWithPath: "/tmp/My Vault/50% & #1/İş notu.md")
        let link = try #require(ObsidianLink.open(file))
        let raw = link.absoluteString
        #expect(raw.hasPrefix("obsidian://open?path=/tmp/My%20Vault/50%25%20%26%20%231/"))
        #expect(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "path", value: file.path)])
    }
}

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
