import Foundation

public struct TextEdit: Equatable, Sendable {
    public let range: NSRange
    public let replacement: String
    /// Selection afterwards, in the coordinates of the edited text.
    public let selection: NSRange

    public init(range: NSRange, replacement: String, selection: NSRange) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
    }
}

public enum MarkdownEditing {
    /// Flips `[ ]` and `[x]` on the task line at `offset`. Nil when the line isn't a task or is code.
    public static func toggleTask(in text: NSString, at offset: Int, lines: LineMap, selection: NSRange) -> TextEdit? {
        guard let (item, line) = listItem(in: text, at: offset, lines: lines), let box = item.checkbox else { return nil }
        return TextEdit(
            range: NSRange(location: line.location + box, length: 1),
            replacement: item.isDone ? " " : "x",
            selection: selection
        )
    }

    /// The range of `[ ]` or `[x]` on the line at `offset`.
    public static func checkboxRange(in text: NSString, at offset: Int, lines: LineMap) -> NSRange? {
        guard let (item, line) = listItem(in: text, at: offset, lines: lines), let box = item.checkbox else { return nil }
        return NSRange(location: line.location + box - 1, length: 3)
    }

    /// What Return does inside a list: start the next item, or leave the list when the item is empty.
    public static func newline(in text: NSString, selection: NSRange, lines: LineMap) -> TextEdit? {
        guard selection.length == 0,
              let (item, line) = listItem(in: text, at: selection.location, lines: lines),
              selection.location >= line.location + item.contentStart else { return nil }
        if item.isEmpty {
            return TextEdit(range: line, replacement: "", selection: NSRange(location: line.location, length: 0))
        }
        let insertion = "\n" + item.continuation
        return TextEdit(
            range: selection,
            replacement: insertion,
            selection: NSRange(location: selection.location + insertion.utf16.count, length: 0)
        )
    }

    private static func listItem(in text: NSString, at offset: Int, lines: LineMap) -> (ListItem, NSRange)? {
        let range = lines.lineRange(at: offset)
        let units = Array(text.substring(with: range).utf16)
        guard !MarkdownSyntax.isCodeLine(units, from: lines.state(at: offset)), let item = ListItem(line: units) else {
            return nil
        }
        return (item, range)
    }

    public static func quote(_ text: String) -> String {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { "> " + $0 }
            .joined(separator: "\n")
    }

    /// `block` with the blank lines it needs to stand alone after `preceding`.
    public static func separated(_ block: String, after preceding: String) -> String {
        if preceding.isEmpty || preceding.hasSuffix("\n\n") { return block }
        return (preceding.hasSuffix("\n") ? "\n" : "\n\n") + block
    }
}
