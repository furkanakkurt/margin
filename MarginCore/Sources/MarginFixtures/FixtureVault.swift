import Foundation

/// Generates a vault with nested folders, repeated and look-alike names, hidden entries, links and packages.
public enum FixtureVault {
    public struct FolderNotEmpty: Error {}

    public static func create(at root: URL, notes count: Int) throws {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        guard try files.contentsOfDirectory(atPath: root.path).isEmpty else {
            throw FolderNotEmpty()
        }

        let topics = ["Reading", "Projects", "İstanbul", "Günlük", "Research 10", "Research 9", "Archive"]
        let titles = ["Index", "Meeting", "çalışma", "Café", "README", "Idea", "Şiir 🌿"]
        for number in 0..<count { try autoreleasepool {
            let folder = root
                .appending(path: topics[number % topics.count])
                .appending(path: "Set \(number / topics.count % 40)")
            if number < topics.count * 40 {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            let isRepeated = number % 10 == 0
            let title = isRepeated ? "\(titles[number / 10 % titles.count]) \(number / 280)" : "Note \(number)"
            let body = "# \(title)\n\nSynthetic note \(number).\n"
            try Data(body.utf8).write(to: folder.appending(path: title + ".md"))
        } }

        try files.createDirectory(at: root.appending(path: ".obsidian"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appending(path: ".obsidian/app.json"))
        try Data("hidden".utf8).write(to: root.appending(path: ".hidden.md"))
        try files.createDirectory(at: root.appending(path: "node_modules/pkg"), withIntermediateDirectories: true)
        try Data("vendor".utf8).write(to: root.appending(path: "node_modules/pkg/readme.md"))
        try files.createDirectory(at: root.appending(path: "Tool.app/Contents"), withIntermediateDirectories: true)
        try Data("package".utf8).write(to: root.appending(path: "Tool.app/Contents/inside.md"))
        try Data("text".utf8).write(to: root.appending(path: "plain.txt"))
        try Data("upper".utf8).write(to: root.appending(path: "UPPER.MD"))
        try files.createSymbolicLink(at: root.appending(path: "linked.md"), withDestinationURL: root.appending(path: "UPPER.MD"))
        try files.createSymbolicLink(at: root.appending(path: "Linked Folder"), withDestinationURL: URL(fileURLWithPath: "/etc"))
    }
}
