import Foundation

extension MarkdownEditing {
    private static let marker = "**"

    private struct Change {
        let offset: Int
        let removed: Int
        let inserted: String
        /// A marker inserted at the end of the selection stays outside it.
        var isClosing = false
    }

    /// Turns bold on or off for the selection, or for the word at the cursor. Without a word, it starts bold text at
    /// the cursor, or ends the bold text that is being typed. Nil when there is nothing to format, for example in code.
    public static func toggleBold(in text: NSString, selection: NSRange, lines: LineMap) -> TextEdit? {
        if selection.length == 0, let edit = toggleAtCursor(in: text, at: selection.location, lines: lines) { return edit }

        var parts: [(line: NSRange, target: Range<Int>, bold: [Range<Int>])] = []
        var location = selection.location
        repeat {
            let line = lines.lineRange(at: location)
            let units = Array(text.substring(with: line).utf16)
            let state = lines.state(at: location)
            if !MarkdownSyntax.isCodeLine(units, from: state) {
                let spans = MarkdownSyntax.spans(in: units, from: state)
                let selected = max(0, selection.location - line.location)..<min(units.count, NSMaxRange(selection) - line.location)
                if let target = target(in: units, selected: selected, spans: spans) {
                    parts.append((line, target, spans.filter { $0.style == .bold }.map(\.range)))
                }
            }
            location = max(NSMaxRange(line), location) + 1
        } while location < NSMaxRange(selection)
        guard !parts.isEmpty else { return nil }

        let isBold = parts.allSatisfy { part in part.bold.contains { $0.contains(part.target) } }
        let changes = parts.flatMap { line, target, bold -> [Change] in
            let start = line.location
            let touching = bold.filter { $0.overlaps(target) }
            if !isBold, touching.contains(where: { $0.contains(target) }) { return [] }
            let removals = touching.flatMap { range in
                [range.lowerBound, range.upperBound - 2].map { Change(offset: start + $0, removed: 2, inserted: "") }
            }
            if isBold { return removals }
            let whole = touching.reduce(target) { min($0.lowerBound, $1.lowerBound)..<max($0.upperBound, $1.upperBound) }
            return [Change(offset: start + whole.lowerBound, removed: 0, inserted: marker)] + removals
                + [Change(offset: start + whole.upperBound, removed: 0, inserted: marker, isClosing: true)]
        }
        return edit(text, applying: changes, selection: selection)
    }

    private static func toggleAtCursor(in text: NSString, at cursor: Int, lines: LineMap) -> TextEdit? {
        let line = lines.lineRange(at: cursor)
        let units = Array(text.substring(with: line).utf16)
        let state = lines.state(at: cursor)
        guard !MarkdownSyntax.isCodeLine(units, from: state) else { return nil }
        let position = cursor - line.location
        let before = String(decoding: units[..<position], as: UTF16.self)

        let isInside = before.components(separatedBy: marker).count.isMultiple(of: 2)
        if isInside, units[position...].starts(with: marker.utf16) {
            if before.hasSuffix(marker) {
                return TextEdit(range: NSRange(location: cursor - 2, length: 4), replacement: "", selection: NSRange(location: cursor - 2, length: 0))
            }
            // Bold text can't end with a space, so the space moves behind the marker.
            let blanks = units[..<position].reversed().prefix { $0.isBlank }.count
            let end = NSRange(location: cursor + 2, length: 0)
            guard blanks > 0 else { return TextEdit(range: end, replacement: "", selection: end) }
            let space = text.substring(with: NSRange(location: cursor - blanks, length: blanks))
            return TextEdit(range: NSRange(location: cursor - blanks, length: blanks + 2), replacement: marker + space, selection: end)
        }

        let spans = MarkdownSyntax.spans(in: units, from: state)
        guard position < MarkdownSyntax.contentStart(of: units)
            || target(in: units, selected: position..<position, spans: spans) == nil else { return nil }
        let start = line.location + max(position, MarkdownSyntax.contentStart(of: units))
        return TextEdit(
            range: NSRange(location: start, length: 0), replacement: marker + marker, selection: NSRange(location: start + 2, length: 0)
        )
    }

    /// The part of a line to format: without list markers and outer spaces, and with whole links and inline code.
    private static func target(in line: [UInt16], selected: Range<Int>, spans: [MarkdownSyntax.Span]) -> Range<Int>? {
        var start = max(selected.lowerBound, MarkdownSyntax.contentStart(of: line))
        var end = selected.upperBound
        guard start <= end else { return nil }
        if selected.isEmpty {
            while start > 0, line[start - 1].isWordUnit { start -= 1 }
            while end < line.count, line[end].isWordUnit { end += 1 }
        }
        while start < end, line[start].isBlank { start += 1 }
        while start < end, line[end - 1].isBlank { end -= 1 }
        guard start < end else { return nil }

        for span in spans {
            var whole = span.range
            switch span.style {
            case .code, .wikilink: break
            case .link: whole = whole.lowerBound..<(spans.first { $0.style == .url && $0.range.lowerBound == whole.upperBound }?.range.upperBound ?? whole.upperBound)
            case .url: whole = (spans.first { $0.style == .link && $0.range.upperBound == whole.lowerBound }?.range.lowerBound ?? whole.lowerBound)..<whole.upperBound
            default: continue
            }
            if whole.lowerBound > 0, line[whole.lowerBound - 1] == .exclamation { whole = (whole.lowerBound - 1)..<whole.upperBound }
            if whole.overlaps(start..<end) {
                start = min(start, whole.lowerBound)
                end = max(end, whole.upperBound)
            }
        }
        return start..<end
    }

    /// Joins the changes into one edit, so they are one undo step, and keeps the same text selected.
    private static func edit(_ text: NSString, applying changes: [Change], selection: NSRange) -> TextEdit? {
        let changes = changes.enumerated().sorted { ($0.element.offset, $0.offset) < ($1.element.offset, $1.offset) }.map(\.element)
        guard let first = changes.first, let last = changes.last else { return nil }
        let range = NSRange(location: first.offset, length: last.offset + last.removed - first.offset)
        var replacement = ""
        var position = first.offset
        for change in changes {
            replacement += text.substring(with: NSRange(location: position, length: change.offset - position)) + change.inserted
            position = change.offset + change.removed
        }
        func moved(_ index: Int) -> Int {
            changes.reduce(index) { result, change in
                guard change.offset < index || (change.offset == index && !change.isClosing) else { return result }
                return result + change.inserted.utf16.count - min(change.removed, index - change.offset)
            }
        }
        let start = moved(selection.location)
        return TextEdit(range: range, replacement: replacement, selection: NSRange(location: start, length: max(0, moved(NSMaxRange(selection)) - start)))
    }
}

private extension Range<Int> {
    func contains(_ other: Range<Int>) -> Bool { lowerBound <= other.lowerBound && other.upperBound <= upperBound }
}
