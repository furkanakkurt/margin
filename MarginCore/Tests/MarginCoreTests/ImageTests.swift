import Foundation
import Testing
@testable import MarginCore

@Suite struct ImageTests {
    private func embeds(_ line: String) -> [ImageEmbed] {
        let units = Array(line.utf16)
        return ImageEmbed.embeds(in: units, spans: MarkdownSyntax.spans(in: units, from: .text))
    }

    @Test(arguments: [
        ("![[a b.png]]", ["a b.png"]), ("- 👧 ![[a.PNG|300]] and ![x](b%20c.jpg)", ["a.PNG", "b c.jpg"]),
        ("![](<b c.jpg> \"t\")", ["b c.jpg"]), ("![](b.jpg \"t\")", ["b.jpg"]),
        ("[[a.png]]", []), ("`![[a.png]]`", []), ("\\![[a.png]]", []), ("![[Note]]", []), ("![](https://x.y/a.png)", []), ("![[|]]", []),
    ])
    func findsLocalImages(_ line: String, _ targets: [String]) {
        #expect(embeds(line).map(\.target) == targets)
    }

    @Test func readsTheWidth() {
        #expect(["![[a.png|300]]", "![[a.png|300x200]]", "![alt|120](a.png)", "![alt](a.png)", "![[a.png|-4]]"].map { embeds($0)[0].width }
            == [300, 300, 120, nil, nil])
    }

    @Test func resolvesFromTheRootThenTheNoteThenAnywhere() {
        let listing = VaultListing(notes: [], folders: [], images: ["a.png", "Work/a.png", "Work/img/b.png", "Çay.png"].map { path($0) })
        let note = path("Work/Plan.md")
        func resolve(_ target: String) -> String? { ImageEmbed.resolve(target, from: note, in: listing)?.string }
        #expect(resolve("a.png") == "a.png")
        #expect(resolve("./img/b.png") == "Work/img/b.png")
        #expect(resolve("img/B.png") == "Work/img/b.png")
        #expect(resolve("../çay.png") == "Çay.png")
        #expect(resolve("b.png") == "Work/img/b.png")
        #expect(resolve("other/b.png") == nil)
        #expect(resolve("../../a.png") == nil)
    }

    @Test(arguments: [
        ("{}", "x.png", "![[x.png]]"),
        (#"{"attachmentFolderPath":"./"}"#, "Work/x.png", "![[x.png]]"),
        (#"{"attachmentFolderPath":"./img","newLinkFormat":"relative"}"#, "Work/img/x.png", "![[img/x.png]]"),
        (#"{"attachmentFolderPath":"Files/In","newLinkFormat":"relative","useMarkdownLinks":true}"#, "Files/In/x.png", "![](../Files/In/x.png)"),
        (#"{"attachmentFolderPath":"Files","newLinkFormat":"absolute"}"#, "Files/x.png", "![[Files/x.png]]"),
        (#"{"attachmentFolderPath":"../../outside"}"#, "x.png", "![[x.png]]"),
        ("not json", "x.png", "![[x.png]]"),
    ])
    func followsTheObsidianSettings(_ settings: String, _ saved: String, _ embed: String) throws {
        let sandbox = try Sandbox()
        try sandbox.write(settings, to: ".obsidian/app.json")
        try sandbox.write("", to: "Work/Plan.md")
        let rules = sandbox.root.attachmentRules()
        let image = try sandbox.root.addImage(Data([1, 2]), named: "x.png", for: path("Work/Plan.md"), rules: rules)
        #expect(image.string == saved)
        #expect(try sandbox.bytes(saved) == Data([1, 2]))
        let listing = try sandbox.root.list()
        #expect(rules.embed(image, in: path("Work/Plan.md"), listing: listing) == embed)
        #expect(ImageEmbed.resolve(embeds(embed)[0].target, from: path("Work/Plan.md"), in: listing) == image)
    }

    @Test func aChosenFolderKeepsTheLinkSettings() throws {
        let sandbox = try Sandbox()
        try sandbox.write(#"{"attachmentFolderPath":"./img","newLinkFormat":"relative"}"#, to: ".obsidian/app.json")
        try sandbox.write("", to: "Work/Plan.md")
        for (folder, saved, embed) in [("Files/In", "Files/In/x.png", "![[../Files/In/x.png]]"), ("", "x.png", "![[../x.png]]")] {
            let rules = sandbox.root.attachmentRules().saving(in: path(folder))
            let image = try sandbox.root.addImage(Data([1]), named: "x.png", for: path("Work/Plan.md"), rules: rules)
            #expect(image.string == saved)
            #expect(rules.embed(image, in: path("Work/Plan.md"), listing: try sandbox.root.list()) == embed)
        }
    }

    @Test func neverReplacesAnImage() throws {
        let sandbox = try Sandbox()
        let rules = AttachmentRules()
        let names = try (1...3).map { try sandbox.root.addImage(Data([$0]), named: "a[1].png", for: path("N.md"), rules: rules).string }
        #expect(names == ["a-1-.png", "a-1- 1.png", "a-1- 2.png"])
        #expect(try sandbox.bytes("a-1-.png") == Data([1]))
        #expect(try sandbox.allEntries() == Set(names))
    }

    @Test func doesNotWriteThroughALinkedFolder() throws {
        let sandbox = try Sandbox()
        let outside = sandbox.folder.appending(path: "Outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: sandbox.vaultURL.appending(path: "Files"), withDestinationURL: outside)
        let rules = AttachmentRules(settings: Data(#"{"attachmentFolderPath":"Files"}"#.utf8))
        #expect(throws: VaultError.self) { try sandbox.root.addImage(Data([1]), named: "x.png", for: path("N.md"), rules: rules) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    }
}
