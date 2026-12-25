import Foundation

/// The marker of a list line. All offsets are UTF-16 and relative to the start of the line.
public struct ListItem: Equatable, Sendable {
    public let indent: Int
    public let markerEnd: Int
    /// Offset of the character between the brackets of a task.
    public let checkbox: Int?
    public let isDone: Bool
    public let contentStart: Int
    public let isEmpty: Bool
    /// Text that starts the next item: same indentation, next number, unchecked box.
    public let continuation: String

    public init?(line: [UInt16]) {
        let indent = line.prefix { $0.isBlank }.count
        guard indent < line.count else { return nil }
        let indentation = String(decoding: line[..<indent], as: UTF16.self)

        var end = indent
        let nextMarker: String
        if "-*+".utf16.contains(line[indent]) {
            nextMarker = String(decoding: [line[indent]], as: UTF16.self)
            end += 1
        } else {
            let digits = line[indent...].prefix { $0.isDigit }
            guard (1...9).contains(digits.count), digits.endIndex < line.count,
                  ".)".utf16.contains(line[digits.endIndex]),
                  let number = Int(String(decoding: digits, as: UTF16.self)) else { return nil }
            nextMarker = "\(number + 1)" + String(decoding: [line[digits.endIndex]], as: UTF16.self)
            end = digits.endIndex + 1
        }
        guard end < line.count, line[end].isBlank else { return nil }

        self.indent = indent
        markerEnd = end
        var content = end + line[end...].prefix { $0.isBlank }.count
        if content + 2 < line.count, line[content] == .openBracket, line[content + 2] == .closeBracket,
           " xX".utf16.contains(line[content + 1]), content + 3 == line.count || line[content + 3].isBlank {
            checkbox = content + 1
            isDone = line[content + 1] != .space
            content += 3
            content += line[content...].prefix { $0.isBlank }.count
        } else {
            checkbox = nil
            isDone = false
        }
        contentStart = content
        isEmpty = content == line.count
        continuation = indentation + nextMarker + " " + (checkbox == nil ? "" : "[ ] ")
    }

    public init?(_ line: String) {
        self.init(line: Array(line.utf16))
    }
}
