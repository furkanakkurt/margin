import Foundation

public enum Emphasis: Sendable {
    case bold, italic

    var marker: String { self == .bold ? "**" : "*" }
    var style: MarkdownSyntax.Style { self == .bold ? .bold : .italic }
}

extension MarkdownEditing {
    private struct Change {
        let offset: Int
        let removed: Int
        let inserted: String
        /// A marker inserted at the end of the selection stays outside it.
        var isClosing = false
    }

    /// Turns bold or italic on or off for the selection, or for the word at the cursor. Without a word, it starts the
    /// style at the cursor, or ends the style that is being typed. Nil when there is nothing to format, for example in code.
    public static func toggle(_ emphasis: Emphasis, in text: NSString, selection: NSRange, lines: LineMap) -> TextEdit? {
        if selection.length == 0, let edit = toggleAtCursor(emphasis, in: text, at: selection.location, lines: lines) { return edit }

        var parts: [(line: NSRange, target: Range<Int>, styled: [Range<Int>])] = []
        var location = selection.location
        repeat {
            let line = lines.lineRange(at: location)
            let units = Array(text.substring(with: line).utf16)
            let state = lines.state(at: location)
            if !MarkdownSyntax.isCodeLine(units, from: state) {
                let spans = MarkdownSyntax.spans(in: units, from: state)
                let selected = max(0, selection.location - line.location)..<min(units.count, NSMaxRange(selection) - line.location)
                if let target = target(in: units, selected: selected, spans: spans) {
                    parts.append((line, target, spans.filter { $0.style == emphasis.style }.map(\.range)))
                }
            }
            location = max(NSMaxRange(line), location) + 1
        } while location < NSMaxRange(selection)
        guard !parts.isEmpty else { return nil }

        let marker = emphasis.marker
        let isStyled = parts.allSatisfy { part in part.styled.contains { $0.contains(part.target) } }
        let changes = parts.flatMap { line, target, styled -> [Change] in
            let start = line.location
            let touching = styled.filter { $0.overlaps(target) }
            if !isStyled, touching.contains(where: { $0.contains(target) }) { return [] }
            let removals = touching.flatMap { range in
                [range.lowerBound, range.upperBound - marker.count].map { Change(offset: start + $0, removed: marker.count, inserted: "") }
            }
            if isStyled { return removals }
            let whole = touching.reduce(target) { min($0.lowerBound, $1.lowerBound)..<max($0.upperBound, $1.upperBound) }
            return [Change(offset: start + whole.lowerBound, removed: 0, inserted: marker)] + removals
                + [Change(offset: start + whole.upperBound, removed: 0, inserted: marker, isClosing: true)]
        }
        return edit(text, applying: changes, selection: selection)
    }

    private static func toggleAtCursor(_ emphasis: Emphasis, in text: NSString, at cursor: Int, lines: LineMap) -> TextEdit? {
        let line = lines.lineRange(at: cursor)
        let units = Array(text.substring(with: line).utf16)
        let state = lines.state(at: cursor)
        guard !MarkdownSyntax.isCodeLine(units, from: state) else { return nil }
        let position = cursor - line.location
        let contentStart = MarkdownSyntax.contentStart(of: units)
        let marker = emphasis.marker
        let following = units[position...].prefix { $0 == .asterisk }.count

        if position >= contentStart, following >= marker.count {
            let open = openEmphasis(in: units[contentStart..<position])
            if open.startsAtCursor.contains(emphasis) {
                let start = cursor - marker.count
                return TextEdit(
                    range: NSRange(location: start, length: marker.count * 2), replacement: "", selection: NSRange(location: start, length: 0)
                )
            }
            if let depth = open.groups.lastIndex(where: { $0.contains(emphasis) }) {
                // Ending the outer style ends the inner one as well.
                let isInner = depth == open.groups.count - 1
                return leave(isInner ? marker.count : following, in: text, at: cursor, blanks: units[..<position].reversed().prefix { $0.isBlank }.count)
            }
        }

        let spans = MarkdownSyntax.spans(in: units, from: state)
        guard position < contentStart || target(in: units, selected: position..<position, spans: spans) == nil else { return nil }
        let start = line.location + max(position, contentStart)
        return TextEdit(
            range: NSRange(location: start, length: 0), replacement: marker + marker,
            selection: NSRange(location: start + marker.count, length: 0)
        )
    }

    /// Moves the cursor behind the closing marker. Styled text can't end with a space, so spaces move with it.
    private static func leave(_ length: Int, in text: NSString, at cursor: Int, blanks: Int) -> TextEdit {
        let end = NSRange(location: cursor + length, length: 0)
        guard blanks > 0 else { return TextEdit(range: end, replacement: "", selection: end) }
        let closing = text.substring(with: NSRange(location: cursor, length: length))
        let space = text.substring(with: NSRange(location: cursor - blanks, length: blanks))
        return TextEdit(range: NSRange(location: cursor - blanks, length: blanks + length), replacement: closing + space, selection: end)
    }

    /// Styles that begin in `text` and don't end there, outermost first. `***` opens both in one group.
    private static func openEmphasis(in text: ArraySlice<UInt16>) -> (groups: [[Emphasis]], startsAtCursor: [Emphasis]) {
        var groups: [[Emphasis]] = []
        var startsAtCursor: [Emphasis] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard text[index] == .asterisk else {
                index += text[index] == .backslash ? 2 : 1
                continue
            }
            let run = text[index...].prefix { $0 == .asterisk }.count
            let end = index + run
            let isAlone = (index == text.startIndex || text[index - 1].isBlank) && end < text.endIndex && text[end].isBlank
            let styles: [Emphasis] = isAlone ? [] : run == 1 ? [.italic] : run == 2 ? [.bold] : run == 3 ? [.bold, .italic] : []
            let opened = styles.filter { style in !groups.contains { $0.contains(style) } }
            groups = groups.map { $0.filter { !styles.contains($0) } }.filter { !$0.isEmpty }
            if !opened.isEmpty { groups.append(opened) }
            if end == text.endIndex { startsAtCursor = opened }
            index = end
        }
        return (groups, startsAtCursor)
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
            case .bold, .italic, .strikethrough:
                // Half of another style can't be formatted, because the markers would cross.
                if whole.contains(start..<end) || (start..<end).contains(whole) { continue }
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
