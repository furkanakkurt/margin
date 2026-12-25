import Foundation
import Testing
@testable import MarginCore

@Suite struct CaptureTests {
    /// The same file is checked by ChromeCapture/tests, so both sides agree on the format.
    @Test func matchesTheSharedFixtures() throws {
        let file = Bundle.module.bundleURL.appending(path: "Fixtures/captures.json")
        let location = FileManager.default.fileExists(atPath: file.path)
            ? file : Bundle.module.bundleURL.appending(path: "Contents/Resources/Fixtures/captures.json")
        let fixtures = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: location)) as? [[String: Any]])
        #expect(fixtures.count == 12)
        for fixture in fixtures {
            let name = fixture["name"] as! String
            let json = try JSONSerialization.data(withJSONObject: fixture["payload"]!)
            let payload = Capture.prefix + "\n" + String(decoding: json, as: UTF8.self)
            if fixture["valid"] as! Bool {
                #expect(try Capture.parse(payload).markdown() == fixture["markdown"] as! String, "\(name)")
            } else {
                #expect(throws: Capture.Problem.self, "\(name)") { try Capture.parse(payload) }
            }
        }
    }

    @Test func rejectsForeignAndOversizedText() {
        #expect(throws: Capture.Problem.notACapture) { try Capture.parse("just text") }
        #expect(throws: Capture.Problem.notACapture) { try Capture.parse("MARGIN_CAPTURE_V2\n{}") }
        #expect(throws: Capture.Problem.malformed) { try Capture.parse("MARGIN_CAPTURE_V1\nnot json") }
        let big = "MARGIN_CAPTURE_V1\n" + String(repeating: "x", count: Capture.maximumBytes)
        #expect(throws: Capture.Problem.tooLarge) { try Capture.parse(big) }
    }

    @Test(arguments: [
        ("A / B: C?", "A B C"), ("...", "Untitled"), ("", "Untitled"), ("[[x]] #tag | site", "x tag site"),
        (String(repeating: "ş", count: 300), String(repeating: "ş", count: 80)),
    ])
    func suggestsValidNoteNames(_ title: String, _ expected: String) throws {
        let capture = Capture(title: title, url: "https://a.b", selection: "")
        #expect(capture.suggestedTitle == expected)
        _ = try NoteName.fileName(forTitle: capture.suggestedTitle)
    }

    @Test func appendedBlocksGetOneBlankLine() {
        #expect(MarkdownEditing.separated("b", after: "") == "b")
        #expect(MarkdownEditing.separated("b", after: "a") == "\n\nb")
        #expect(MarkdownEditing.separated("b", after: "a\n") == "\nb")
        #expect(MarkdownEditing.separated("b", after: "a\n\n") == "b")
    }
}
