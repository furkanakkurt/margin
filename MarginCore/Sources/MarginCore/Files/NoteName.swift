import Foundation

public enum NoteName {
    public enum Problem: LocalizedError, Equatable, Sendable {
        case empty
        case hidden
        case separator
        case colon
        case controlCharacter
        case tooLong

        public var errorDescription: String? { message }

        public var message: String {
            switch self {
            case .empty: "Enter a name."
            case .hidden: "Names can't start with a dot."
            case .separator: "Names can't contain / or \\."
            case .colon: "Names can't contain a colon."
            case .controlCharacter: "Names can't contain control characters."
            case .tooLong: "This name is too long for the file system."
            }
        }
    }

    static let maximumBytes = 255

    public static func isNote(_ name: String) -> Bool {
        name.count > 3 && name.suffix(3).lowercased() == ".md"
    }

    public static func removingExtension(_ name: String) -> String {
        isNote(name) ? String(name.dropLast(3)) : name
    }

    /// Validates a typed title and returns the file name to create.
    public static func fileName(forTitle input: String) throws(Problem) -> String {
        var title = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.lowercased().hasSuffix(".md") {
            title = String(title.dropLast(3)).trimmingCharacters(in: .whitespaces)
        }
        try validate(title, reservedBytes: 3)
        return title + ".md"
    }

    public static func folderName(for input: String) throws(Problem) -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        try validate(name, reservedBytes: 0)
        return name
    }

    private static func validate(_ name: String, reservedBytes: Int) throws(Problem) {
        if name.isEmpty { throw .empty }
        if name.hasPrefix(".") { throw .hidden }
        if name.contains("/") || name.contains("\\") { throw .separator }
        if name.contains(":") { throw .colon }
        if name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            throw .controlCharacter
        }
        if name.utf8.count + reservedBytes > maximumBytes { throw .tooLong }
    }

    /// Yields "Title 1.md", "Title 2.md" and so on, until `isTaken` says the name is free.
    public static func numbered(_ fileName: String, isTaken: (String) -> Bool) -> String? {
        let title = removingExtension(fileName)
        return (1...9_999).lazy
            .map { "\(title) \($0).md" }
            .first { $0.utf8.count <= maximumBytes && !isTaken($0) }
    }
}
