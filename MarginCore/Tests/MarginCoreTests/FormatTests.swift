import Foundation
import Testing
@testable import MarginCore

@Suite struct FormatTests {
    @Test(arguments: [
        "", "a", "a\n", "a\r\nb\r\n", "a\r\nb", "a\rb\r", "\u{FEFF}a\r\n", "\u{FEFF}", "\u{FEFF}\u{FEFF}x",
        "---\ntags: [x]\n---\n\n# Başlık İı 👩‍👩‍👧 e\u{0301}\n\n```js\nlet a\n```\n<div>{{x}}</div>\n![[embed]]  \n\n\n",
        "line\u{2028}separator\u{85}next\u{0C}\n",
    ])
    func roundTripsExactBytes(_ text: String) throws {
        let data = Data(text: text)
        let decoded = try NoteFormat.decode(data)
        #expect(!decoded.text.utf8.contains(13))
        #expect(decoded.format.encode(decoded.text) == data)
    }

    @Test func keepsConventionsAfterAnEdit() throws {
        let (text, format) = try NoteFormat.decode(Data(text: "\u{FEFF}one\r\ntwo"))
        #expect(format.encode(text + "\nthree") == Data(text: "\u{FEFF}one\r\ntwo\r\nthree"))
        #expect(NoteFormat.newFile.encode("pasted\r\ntext\r") == Data(text: "pasted\ntext\n"))
    }

    @Test(arguments: [
        (Data(text: "a\r\nb\n"), NoteFormat.Unsupported.mixedNewlines),
        (Data(text: "a\rb\n"), .mixedNewlines),
        (Data(text: "a\r\r\n"), .mixedNewlines),
        (Data([0x61, 0xFF, 0xFE]), .invalidEncoding),
        (Data([0x61, 0x00]), .binary),
        (Data(repeating: 0x61, count: NoteFormat.maximumBytes + 1), .tooLarge),
    ])
    func rejectsWhatItCannotRepresent(_ data: Data, _ expected: NoteFormat.Unsupported) {
        #expect(throws: expected) { try NoteFormat.decode(data) }
    }

    @Test(arguments: [
        ("  Plan  ", "Plan.md"), ("Plan.md", "Plan.md"), ("Plan.MD", "Plan.md"), ("a.md.md", "a.md.md"),
        ("Şiir 🌿", "Şiir 🌿.md"), ("v1.2", "v1.2.md"),
    ])
    func acceptsNames(_ input: String, _ expected: String) throws {
        #expect(try NoteName.fileName(forTitle: input) == expected)
    }

    @Test(arguments: [
        ("", NoteName.Problem.empty), ("   ", .empty), (".md", .empty), (".hidden", .hidden), ("..", .hidden),
        ("a/b", .separator), ("a\\b", .separator), ("a:b", .colon), ("a\u{7}b", .controlCharacter),
        ("a\nb", .controlCharacter), (String(repeating: "ş", count: 127), .tooLong),
    ])
    func rejectsNames(_ input: String, _ expected: NoteName.Problem) {
        #expect(throws: expected) { try NoteName.fileName(forTitle: input) }
    }

    @Test func pathsCannotLeaveTheVault() {
        for bad in ["/etc", "../x", "a/../b", "a//b", "./a", "a/", "a/.", "a\0b"] {
            #expect(VaultPath(bad) == nil, "\(bad)")
        }
        #expect(path("a/b.md").parent == path("a"))
        #expect(path("a/b.md").title == "b")
        #expect(path("b.md").parent.isRoot)
    }
}
