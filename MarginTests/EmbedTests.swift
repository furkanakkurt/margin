import AppKit
import Testing
@testable import Margin
@testable import MarginCore

extension AppTests {
@MainActor
@Suite(.serialized) struct EmbedTests {
    /// What the reader sees on each line, which can differ from the text in the note.
    private func shownLines(_ app: AppHarness) -> [String] {
        let layout = app.editor.textView.textLayoutManager!
        var lines: [String] = []
        layout.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            let paragraph = fragment.textElement as? NSTextParagraph
            lines.append(paragraph?.attributedString.string.trimmingCharacters(in: .newlines) ?? "")
            return true
        }
        return lines
    }

    @Test func listMarkersAreShownAsBulletsAndSavedAsTyped() async throws {
        let app = try await AppHarness(["A.md": "* star\n  + plus\n1. one\n- [ ] task\n`- code`\n-5\n```\n- code\n```\n"])
        defer { app.tearDown() }
        await app.open("A.md")
        #expect(shownLines(app).prefix(8) == ["• star", "  • plus", "1. one", "- [ ] task", "`- code`", "-5", "```", "- code"])
        app.editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        app.type("- new\n")
        #expect(shownLines(app).first == "• new")
        #expect(app.editor.text.hasPrefix("- new\n* star"))
        #expect(await app.workspace.active!.session!.save())
        #expect(app.disk("A.md")?.hasPrefix("- new\n* star\n  + plus") == true)
    }

    // MARK: Levels

    @Test func tabChangesTheLevelOfAListItem() async throws {
        let app = try await AppHarness(["A.md": "- one\n- two\nplain"])
        defer { app.tearDown() }
        await app.open("A.md")
        let view = app.editor.textView
        view.setSelectedRange(NSRange(location: 11, length: 0))
        app.press("tab")
        #expect(app.editor.text == "- one\n\t- two\nplain")
        #expect(view.selectedRange() == NSRange(location: 12, length: 0))
        #expect(shownLines(app)[1] == "\t• two")
        app.press("tab", .shift)
        #expect(app.editor.text == "- one\n- two\nplain")
        app.press("tab", .shift)
        #expect(app.editor.text == "- one\n- two\nplain")
        #expect(app.panel.firstResponder === view)

        view.setSelectedRange(NSRange(location: 2, length: 7))
        app.press("tab")
        #expect(app.editor.text == "\t- one\n\t- two\nplain")
        app.press("z", .command)
        #expect(app.editor.text == "- one\n- two\nplain")

        view.setSelectedRange(NSRange(location: 17, length: 0))
        app.press("tab")
        #expect(app.editor.text == "- one\n- two\nplain\t")

        app.press("a", .command)
        app.type("- one\n- two\n- three with a line that is long enough to wrap in this window\n- [ ] task\n1. number")
        for (line, levels) in [("two", 1), ("three", 2), ("task", 1), ("number", 1)] {
            view.setSelectedRange((view.string as NSString).range(of: line))
            for _ in 0..<levels { app.press("tab") }
        }
        #expect(app.editor.text.hasPrefix("- one\n\t- two\n\t\t- three"))
        try app.snapshot("levels")
    }

    @Test(arguments: [340.0, 440], [15.0, 24])
    func wrappedLinesStartUnderTheTextOfTheItem(_ width: Double, _ fontSize: Double) async throws {
        let long = "words that need more than one line in every window that this test opens, however large"
        let prefixes = ["- ", "\t- ", "\t\t- ", "    * ", "1. ", "\t12) ", "- [ ] ", "\t- [x] ", "> - "]
        let app = try await AppHarness(
            ["A.md": (prefixes.map { $0 + long } + ["\t\t\t\t\t\t\t\t\t- " + long, long]).joined(separator: "\n")],
            size: NSSize(width: width, height: 540)
        )
        defer { app.tearDown() }
        app.preferences.fontSize = fontSize
        await app.open("A.md")
        app.panel.layoutIfNeeded()
        try app.snapshot("wrapped-\(Int(width))-\(Int(fontSize))")

        let layout = app.editor.textView.textLayoutManager!
        var fragments: [NSTextLayoutFragment] = []
        layout.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragments.append($0); return true }
        for (prefix, fragment) in zip(prefixes, fragments) {
            let lines = fragment.textLineFragments
            try #require(lines.count > 1)
            let text = lines[0].typographicBounds.minX + lines[0].locationForCharacter(at: prefix.utf16.count).x
            for line in lines.dropFirst() { #expect(abs(line.typographicBounds.minX - text) < 0.5, "\(prefix)") }
        }
        // Very deep items keep room for their text, and other paragraphs stay at the edge.
        let available = try #require(app.editor.textView.textContainer).size.width
        #expect(fragments[prefixes.count].textLineFragments.last!.typographicBounds.minX < available * 0.6)
        #expect(fragments[prefixes.count + 1].textLineFragments[1].typographicBounds.minX == 0)
    }

    @Test func tabFollowsTheVaultSetting() async throws {
        let app = try await AppHarness(["A.md": "- one", ".obsidian/app.json": #"{"useTab":false}"#])
        defer { app.tearDown() }
        await app.open("A.md")
        app.editor.textView.setSelectedRange(NSRange(location: 5, length: 0))
        app.press("tab")
        #expect(app.editor.text == "    - one")
    }

    // MARK: Code blocks

    @Test(arguments: [Theme.dark, .light])
    func codeBetweenFencesIsOneBlock(_ theme: Theme) async throws {
        let app = try await AppHarness(["A.md": "Before\n\nlet a = 1\n\n# no heading\nAfter\n"], theme: theme)
        defer { app.tearDown() }
        await app.open("A.md")
        app.panel.layoutIfNeeded()
        let view = app.editor.textView
        func blocks() -> [[CGRect]] {
            var groups: [[CGRect]] = [[]]
            view.textLayoutManager!.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
                if let code = fragment as? CodeFragment {
                    groups[groups.count - 1].append(code.background.offsetBy(dx: code.layoutFragmentFrame.minX, dy: code.layoutFragmentFrame.minY))
                } else if groups.last != [] {
                    groups.append([])
                }
                return true
            }
            return groups.filter { !$0.isEmpty }
        }
        func type(_ text: String, before next: String) {
            view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: next).location, length: 0))
            for character in text { character == "\n" ? app.pressReturn() : app.type(String(character)) }
        }
        #expect(blocks().isEmpty)
        type("```swift\n", before: "let a")
        #expect(blocks().map(\.count) == [5])
        type("```\n", before: "After")
        #expect(blocks().map(\.count) == [5])
        #expect(shownLines(app).contains("# no heading"))

        view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
        app.type("- item\n\t```\n\tcode\n\t```\n")
        let width = try #require(view.textContainer).size.width
        try #require(width > 300)
        #expect(blocks().map(\.count) == [5, 3])
        for block in blocks() {
            #expect(block.allSatisfy { $0.minX == block[0].minX && $0.width == width + 16 && $0.height > 10 })
            #expect(zip(block, block.dropFirst()).allSatisfy { $0.maxY == $1.minY })
        }
        // The empty line below the last fence isn't part of the block.
        #expect(blocks()[1][2].height < blocks()[1][1].height * 1.5)
        try app.snapshot("code-\(theme.rawValue.lowercased())")

        type("x", before: "```swift")
        #expect(blocks().first?.count != 5)
    }

    // MARK: Images

    private func board(_ fill: (NSPasteboard) -> Void) -> NSPasteboard {
        let board = NSPasteboard(name: .init("margin-test-" + UUID().uuidString))
        board.clearContents()
        fill(board)
        return board
    }

    private func image(_ type: NSBitmapImageRep.FileType, width: Int = 400, height: Int = 200, dpi: CGFloat = 72) -> Data {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGradient(starting: .systemTeal, ending: .systemIndigo)!.draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: 90)
        NSGraphicsContext.current = nil
        bitmap.size = NSSize(width: CGFloat(width) * 72 / dpi, height: CGFloat(height) * 72 / dpi)
        return bitmap.representation(using: type, properties: [:])!
    }

    private func fragments(_ app: AppHarness) -> [ImageFragment] {
        let layout = app.editor.textView.textLayoutManager!
        var found: [ImageFragment] = []
        layout.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            if let fragment = fragment as? ImageFragment { found.append(fragment) }
            return true
        }
        return found
    }

    @Test func aPastedScreenshotIsSavedLinkedAndShown() async throws {
        let app = try await AppHarness(["Work/A.md": "Before\n", ".obsidian/app.json": #"{"attachmentFolderPath":"Files"}"#])
        defer { app.tearDown() }
        await app.open("Work/A.md")
        let png = image(.png, dpi: 144)
        app.editor.textView.pasteboard = board { $0.setData(png, forType: .png) }
        app.editor.textView.setSelectedRange(NSRange(location: 7, length: 0))
        app.press("v", .command)
        await app.wait("link") { app.editor.text.contains("![[") }

        let name = try #require(app.editor.text.firstMatch(of: /!\[\[(Pasted image \d{14}\.png)\]\]$/)?.1)
        #expect(try Data(contentsOf: app.vaultURL.appending(path: "Files/\(name)")) == png)
        await app.wait("image") { !fragments(app).isEmpty }
        // 400 pixels at 144 dpi are 200 points.
        #expect(fragments(app).first?.topMargin == CGFloat(116))

        app.type("\nAfter")
        #expect(app.editor.text.hasSuffix(".png]]\nAfter"))
        #expect(await app.workspace.active!.session!.save())
        #expect(app.disk("Work/A.md") == app.editor.text)
        app.press("z", .command)
        app.press("z", .command)
        #expect(app.editor.text == "Before\n")
        try app.snapshot("image-undone")
    }

    @Test func settingsChooseTheFolderForPastedImages() async throws {
        let app = try await AppHarness(["A.md": "", "Pics/B.md": "", ".obsidian/app.json": #"{"attachmentFolderPath":"Files"}"#])
        defer { app.tearDown() }
        await app.open("A.md")
        func choose(_ query: String, expecting title: String) throws {
            app.press(",", .command)
            let button = try #require(app.workspace.view.descendants(of: NSButton.self).first {
                $0.accessibilityLabel()?.hasPrefix("Pasted images: ") == true
            })
            button.performClick(nil)
            try app.snapshot("image-folder-picker")
            app.type(query)
            app.pressReturn()
            #expect(button.title == title)
            #expect(button.accessibilityLabel() == "Pasted images: \(title)")
            button.scrollToVisible(button.bounds)
            try app.snapshot("image-folder-\(query)")
            app.workspace.view.overlays.dismissAll()
        }
        func paste(into folder: String) async throws {
            let before = app.editor.text
            app.panel.makeFirstResponder(app.editor.textView)
            app.editor.textView.pasteboard = board { $0.setData(image(.png), forType: .png) }
            app.press("v", .command)
            await app.wait("link") { app.editor.text != before }
            let images = try FileManager.default.contentsOfDirectory(atPath: app.vaultURL.appending(path: folder).path).filter { ImageName.isImage($0) }
            #expect(images.count == 1, "\(folder)")
        }
        try choose("pics", expecting: "Pics")
        #expect(app.preferences.imageFolder == VaultPath("Pics"))
        try await paste(into: "Pics")
        try choose("same", expecting: "Same as Obsidian")
        #expect(app.preferences.imageFolder == nil)
        try await paste(into: "Files")
    }

    @Test func copiedFilesKeepTheirNameAndTIFFBecomesPNG() async throws {
        let app = try await AppHarness(["A.md": ""])
        defer { app.tearDown() }
        await app.open("A.md")
        let outside = app.folder.appending(path: "Photo.jpg")
        let inside = app.vaultURL.appending(path: "Old.png")
        try image(.jpeg).write(to: outside)
        try image(.png).write(to: inside)
        app.editor.textView.pasteboard = board { $0.writeObjects([outside as NSURL, inside as NSURL]) }
        app.press("v", .command)
        await app.wait { app.editor.text == "![[Photo.jpg]]\n![[Old.png]]" }

        app.editor.textView.pasteboard = board { $0.setData(image(.tiff), forType: .tiff) }
        app.press("v", .command)
        await app.wait { app.editor.text.contains("Pasted image") }
        let files = try FileManager.default.contentsOfDirectory(atPath: app.vaultURL.path).filter { ImageName.isImage($0) }
        #expect(files.count == 3)
        let pasted = try #require(files.first { $0.hasPrefix("Pasted") })
        #expect(try Data(contentsOf: app.vaultURL.appending(path: pasted)).starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func textWinsOverAPictureOfTheText() throws {
        let tiff = image(.tiff)
        #expect(PastedImage.read(from: board { $0.setString("cell", forType: .string); $0.setData(tiff, forType: .tiff) }).isEmpty)
        #expect(PastedImage.read(from: board { $0.setString("text", forType: .string) }).isEmpty)
        let address = "https://example.com/a.png"
        #expect(PastedImage.read(from: board {
            $0.setString(address, forType: .string); $0.setString(address, forType: .URL); $0.setData(tiff, forType: .tiff)
        }).count == 1)
    }

    @Test func aFailedPasteIsExplainedAndLeavesTheNoteAlone() async throws {
        let app = try await AppHarness(["A.md": "x"])
        defer { app.tearDown() }
        await app.open("A.md")
        app.editor.textView.pasteboard = board { $0.writeObjects([app.folder.appending(path: "Gone.png") as NSURL]) }
        app.press("v", .command)
        await app.wait { app.overlay is FormSheet }
        #expect(app.editor.text == "x")
    }

    @Test(arguments: [Theme.dark, .light]) func imagesFollowTheFilesAndFitTheWidth(_ theme: Theme) async throws {
        let app = try await AppHarness(
            ["A.md": "- First point\n- Second point\n  - Nested\n\n![[Chart.png]]\n\n![[Chart.png|120]] ![[None.png]]\n\n`![[Chart.png]]`\n"], theme: theme
        )
        defer { app.tearDown() }
        await app.open("A.md")
        #expect(fragments(app).isEmpty)
        let file = app.vaultURL.appending(path: "Chart.png")
        try image(.png, width: 1600, height: 640).write(to: file)
        await app.workspace.vault!.refresh()
        await app.wait("images") { fragments(app).count == 2 }
        let width = try #require(app.editor.textView.textContainer).size.width
        #expect(abs(fragments(app)[0].topMargin - 16 - width * 0.4) <= 2)
        #expect(fragments(app)[1].topMargin == CGFloat(64))
        app.panel.layoutIfNeeded()
        try app.snapshot("images-\(theme.rawValue.lowercased())-loading")
        try await Task.sleep(for: .milliseconds(200))
        try app.snapshot("images-\(theme.rawValue.lowercased())")

        try FileManager.default.removeItem(at: file)
        await app.workspace.vault!.refresh()
        await app.wait("removal") { fragments(app).isEmpty }
    }
}
}
