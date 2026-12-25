import Foundation

/// How the vault indents text, from its Obsidian settings. A vault without settings gets Obsidian's defaults.
public struct Indentation: Equatable, Sendable {
    private(set) var usesTabs = true
    private(set) var tabWidth = 4

    public init(settings: Data? = nil) {
        guard let settings, let values = try? JSONSerialization.jsonObject(with: settings) as? [String: Any] else { return }
        usesTabs = values["useTab"] as? Bool ?? usesTabs
        // Obsidian offers 2 to 8.
        tabWidth = (values["tabSize"] as? Int).map { min(max($0, 2), 8) } ?? tabWidth
    }

    /// Obsidian always uses four spaces, whatever the tab width is.
    private var levelWidth: Int { usesTabs ? tabWidth : 4 }

    func deeper(_ blanks: String) -> String {
        (usesTabs ? "\t" : String(repeating: " ", count: levelWidth)) + blanks
    }

    func shallower(_ blanks: String) -> String {
        let width = blanks.utf16.reduce(0) { $1 == .tab ? $0 + tabWidth - $0 % tabWidth : $0 + 1 }
        let rest = max(0, width - levelWidth)
        guard usesTabs else { return String(repeating: " ", count: rest) }
        return String(repeating: "\t", count: rest / tabWidth) + String(repeating: " ", count: rest % tabWidth)
    }
}

public enum LevelChange: Sendable { case deeper, shallower }

extension MarkdownEditing {
    /// Moves the selected lines one list level. Nil when no list item is selected.
    public static func changeLevel(
        _ change: LevelChange, in text: NSString, selection: NSRange, lines: LineMap, indentation: Indentation
    ) -> TextEdit? {
        // A selection that ends at the start of a line doesn't include that line.
        let last = lines.lineRange(at: max(selection.location, NSMaxRange(selection) - 1)).location
        let first = lines.lineRange(at: selection.location).location
        var start = first
        var end = first
        var replacement = ""
        var hasItem = false
        var (from, to) = (selection.location, NSMaxRange(selection))

        while start <= last {
            let line = lines.lineRange(at: start)
            let units = Array(text.substring(with: line).utf16)
            hasItem = hasItem || !MarkdownSyntax.isCodeLine(units, from: lines.state(at: start)) && ListItem(line: units) != nil
            let old = String(decoding: units.prefix { $0.isBlank }, as: UTF16.self)
            let new = change == .deeper ? indentation.deeper(old) : indentation.shallower(old)

            replacement += text.substring(with: NSRange(location: end, length: start - end)) + new
            end = start + old.utf16.count
            // Both ends move with the text of their line, but never to the line above.
            let delta = new.utf16.count - old.utf16.count
            if start == first { from = max(first, selection.location + delta) }
            if start == last {
                let newStart = first + replacement.utf16.count - new.utf16.count
                to = newStart + max(0, NSMaxRange(selection) - start + delta)
            }
            start = NSMaxRange(line) + 1
        }
        guard hasItem else { return nil }
        return TextEdit(
            range: NSRange(location: first, length: end - first), replacement: replacement,
            selection: NSRange(location: from, length: to - from)
        )
    }
}
