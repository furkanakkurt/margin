import Foundation

/// Finds the parts of a Markdown line to highlight. Works on UTF-16 offsets, which is what TextKit uses.
public enum MarkdownSyntax {
    public enum Style: Equatable, Sendable {
        case heading(level: Int)
        case bold
        case italic
        case strikethrough
        case code
        case codeBlock
        case quote
        case listMarker
        case taskMarker(isDone: Bool)
        case link
        case wikilink
        case url
        case frontmatter
        case delimiter
    }

    public struct Span: Equatable, Sendable {
        public let style: Style
        public let range: Range<Int>
    }

    /// What the lines above leave open at the start of a line.
    public enum LineState: Equatable, Sendable {
        case documentStart
        case text
        case frontmatter
        case fence(marker: UInt16, length: Int)

        public var isCode: Bool {
            switch self {
            case .fence, .frontmatter: true
            case .documentStart, .text: false
            }
        }
    }

    // MARK: Block structure

    /// The state after `line`, which must not include its line break.
    public static func state(after line: some RandomAccessCollection<UInt16>, from state: LineState) -> LineState {
        let line = Array(line)
        switch state {
        case .frontmatter:
            return isFrontmatterEdge(line) ? .text : .frontmatter
        case .fence(let marker, let length):
            guard let fence = fence(in: line), fence.marker == marker, fence.length >= length, fence.isBare else {
                return state
            }
            return .text
        case .documentStart where isFrontmatterEdge(line):
            return .frontmatter
        case .documentStart, .text:
            guard let fence = fence(in: line) else { return .text }
            return .fence(marker: fence.marker, length: fence.length)
        }
    }

    /// True for lines inside a code block and for the fence lines themselves.
    public static func isCodeLine(_ line: some RandomAccessCollection<UInt16>, from state: LineState) -> Bool {
        state.isCode || Self.state(after: line, from: state).isCode
    }

    /// The ends of a code block that a line forms. Lines between the fences form none.
    public struct BlockEdges: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let top = BlockEdges(rawValue: 1)
        public static let bottom = BlockEdges(rawValue: 2)
    }

    /// Nil when the line isn't part of a fenced code block.
    public static func codeBlockEdges(of line: some RandomAccessCollection<UInt16>, from state: LineState) -> BlockEdges? {
        let after = Self.state(after: line, from: state)
        return switch (state, after) {
        case (.fence, .fence): []
        case (.fence, _): .bottom
        case (_, .fence): .top
        default: nil
        }
    }

    private static func isFrontmatterEdge(_ line: [UInt16]) -> Bool {
        line.starts(with: "---".utf16) && line.dropFirst(3).allSatisfy { $0 == .space || $0 == .tab }
    }

    private static func fence(in line: [UInt16]) -> (marker: UInt16, length: Int, isBare: Bool)? {
        // Any indentation is allowed, as in Obsidian, because a block inside a list is indented like its item.
        let indent = line.prefix { $0.isBlank }.count
        guard indent < line.count else { return nil }
        let marker = line[indent]
        guard marker == .backtick || marker == .tilde else { return nil }
        let length = line[indent...].prefix { $0 == marker }.count
        guard length >= 3 else { return nil }
        let info = line[(indent + length)...]
        if marker == .backtick, info.contains(.backtick) { return nil }
        return (marker, length, info.allSatisfy { $0 == .space || $0 == .tab })
    }

    // MARK: Highlighting

    public static func spans(in line: some RandomAccessCollection<UInt16>, from state: LineState) -> [Span] {
        let line = Array(line)
        guard !line.isEmpty else { return [] }
        if isCodeLine(line, from: state) {
            let after = Self.state(after: line, from: state)
            let isFrontmatter = state == .frontmatter || after == .frontmatter
            return [Span(style: isFrontmatter ? .frontmatter : .codeBlock, range: 0..<line.count)]
        }

        var spans: [Span] = []
        var start = 0
        let quoteEnd = quotePrefix(of: line)
        if quoteEnd > 0 {
            spans.append(Span(style: .quote, range: 0..<line.count))
            spans.append(Span(style: .delimiter, range: 0..<quoteEnd))
            start = quoteEnd
        }
        let hashes = line[start...].prefix { $0 == .hash }.count
        if (1...6).contains(hashes), start + hashes == line.count || line[start + hashes] == .space {
            spans.append(Span(style: .heading(level: hashes), range: start..<line.count))
            spans.append(Span(style: .delimiter, range: start..<(start + hashes)))
        } else if let item = ListItem(line: Array(line[start...])) {
            spans.append(Span(style: .listMarker, range: (start + item.indent)..<(start + item.markerEnd)))
            if let box = item.checkbox {
                spans.append(Span(style: .taskMarker(isDone: item.isDone), range: (start + box - 1)..<(start + box + 2)))
            }
        }
        appendInline(line, from: contentStart(of: line), to: line.count, into: &spans)
        return spans
    }

    /// Where the text begins after a quote, heading or list marker.
    public static func contentStart(of line: [UInt16]) -> Int {
        let start = quotePrefix(of: line)
        let hashes = line[start...].prefix { $0 == .hash }.count
        if (1...6).contains(hashes), start + hashes == line.count || line[start + hashes] == .space { return start + hashes }
        return start + (ListItem(line: Array(line[start...]))?.contentStart ?? 0)
    }

    private static func quotePrefix(of line: [UInt16]) -> Int {
        var end = 0
        var index = 0
        while index < line.count, line[index] == .space || line[index] == .greater {
            index += 1
            if line[index - 1] == .greater { end = index }
        }
        return end
    }

    private static func appendInline(_ line: [UInt16], from start: Int, to end: Int, into spans: inout [Span]) {
        var index = start
        while index < end {
            let unit = line[index]
            switch unit {
            case .backslash:
                index += 2
            case .backtick:
                let run = line[index..<end].prefix { $0 == .backtick }.count
                if let close = closingRun(of: .backtick, exactly: run, in: line, from: index + run, to: end) {
                    spans.append(Span(style: .code, range: index..<(close + run)))
                    index = close + run
                } else {
                    index += run
                }
            case .openBracket:
                index = appendLink(line, at: index, to: end, into: &spans) ?? index + 1
            case .asterisk, .underscore, .tilde:
                index = appendEmphasis(line, at: index, start: start, to: end, into: &spans)
            case .lowerH where startsURL(line, at: index, end: end) && (index == start || !line[index - 1].isWordUnit):
                let stop = line[index..<end].firstIndex { $0 == .space || $0 == .tab || $0 == .greater || $0 == .closeParen } ?? end
                spans.append(Span(style: .url, range: index..<stop))
                index = stop
            default:
                index += 1
            }
        }
    }

    private static func startsURL(_ line: [UInt16], at index: Int, end: Int) -> Bool {
        let rest = line[index..<end]
        return rest.starts(with: "https://".utf16) || rest.starts(with: "http://".utf16)
    }

    private static func appendLink(_ line: [UInt16], at open: Int, to end: Int, into spans: inout [Span]) -> Int? {
        if open + 1 < end, line[open + 1] == .openBracket {
            var close = open + 2
            while close + 1 < end {
                if line[close] == .closeBracket, line[close + 1] == .closeBracket {
                    guard close > open + 2 else { return nil }
                    spans.append(Span(style: .wikilink, range: open..<(close + 2)))
                    spans.append(Span(style: .delimiter, range: open..<(open + 2)))
                    spans.append(Span(style: .delimiter, range: close..<(close + 2)))
                    return close + 2
                }
                close += 1
            }
            return nil
        }
        guard let labelEnd = matching(.closeBracket, opening: .openBracket, in: line, from: open, to: end),
              labelEnd + 1 < end, line[labelEnd + 1] == .openParen,
              let destinationEnd = matching(.closeParen, opening: .openParen, in: line, from: labelEnd + 1, to: end)
        else { return nil }
        spans.append(Span(style: .link, range: open..<(labelEnd + 1)))
        spans.append(Span(style: .url, range: (labelEnd + 1)..<(destinationEnd + 1)))
        return destinationEnd + 1
    }

    private static func matching(
        _ close: UInt16, opening: UInt16, in line: [UInt16], from start: Int, to end: Int
    ) -> Int? {
        var depth = 0
        var index = start
        while index < end {
            if line[index] == .backslash {
                index += 2
                continue
            }
            if line[index] == opening { depth += 1 }
            if line[index] == close {
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return nil
    }

    private static func closingRun(
        of marker: UInt16, exactly length: Int, in line: [UInt16], from start: Int, to end: Int
    ) -> Int? {
        var index = start
        while index < end {
            guard line[index] == marker else {
                index += 1
                continue
            }
            let run = line[index..<end].prefix { $0 == marker }.count
            if run == length { return index }
            index += run
        }
        return nil
    }

    private static func appendEmphasis(
        _ line: [UInt16], at open: Int, start: Int, to end: Int, into spans: inout [Span]
    ) -> Int {
        let marker = line[open]
        let run = line[open..<end].prefix { $0 == marker }.count
        let next = open + run
        let isIntraword = marker == .underscore && open > start && line[open - 1].isWordUnit
        let styles: [Style] = switch (marker, run) {
        case (.tilde, 2): [.strikethrough]
        case (.tilde, _): []
        case (_, 1): [.italic]
        case (_, 2): [.bold]
        case (_, 3): [.bold, .italic]
        default: []
        }
        guard !styles.isEmpty, !isIntraword, next < end, !line[next].isBlank else { return next }
        guard let close = emphasisEnd(marker, run: run, in: line, from: next, to: end) else {
            guard run == 3 else { return next }
            // `***a* b**` and `***a** b*`: the styles start together and end apart.
            for (outer, style) in [(2, Style.bold), (1, .italic)] {
                guard let close = emphasisEnd(marker, run: outer, in: line, from: open + outer, to: end),
                      emphasisEnd(marker, run: run - outer, in: line, from: next, to: close) != nil else { continue }
                spans.append(Span(style: style, range: open..<(close + outer)))
                spans.append(Span(style: .delimiter, range: open..<(open + outer)))
                spans.append(Span(style: .delimiter, range: close..<(close + outer)))
                appendInline(line, from: open + outer, to: close, into: &spans)
                return close + outer
            }
            return next
        }

        for style in styles { spans.append(Span(style: style, range: open..<(close + run))) }
        spans.append(Span(style: .delimiter, range: open..<next))
        spans.append(Span(style: .delimiter, range: close..<(close + run)))
        appendInline(line, from: next, to: close, into: &spans)
        return close + run
    }

    private static func emphasisEnd(_ marker: UInt16, run: Int, in line: [UInt16], from start: Int, to end: Int) -> Int? {
        var index = start
        /// Length of the marker that opened a style inside this one.
        var inner = 0
        while index < end {
            if line[index] == .backslash {
                index += 2
                continue
            }
            if line[index] == .backtick {
                let ticks = line[index..<end].prefix { $0 == .backtick }.count
                index = (closingRun(of: .backtick, exactly: ticks, in: line, from: index + ticks, to: end) ?? index) + ticks
                continue
            }
            guard line[index] == marker else {
                index += 1
                continue
            }
            let length = line[index..<end].prefix { $0 == marker }.count
            let after = index + length
            let endsWord = marker != .underscore || after == end || !line[after].isWordUnit
            let canClose = index > start && !line[index - 1].isBlank && endsWord
            if canClose, length == run { return index }
            // `**a *b***`: the inner style ends first.
            if canClose, inner > 0, length == inner + run { return index + inner }
            if canClose, length == inner {
                inner = 0
            } else if length != run, length < 3, after < end, !line[after].isBlank {
                inner = length
            }
            index = after
        }
        return nil
    }
}

extension UInt16 {
    static let space = UInt16(UInt8(ascii: " "))
    static let tab = UInt16(UInt8(ascii: "\t"))
    static let newline = UInt16(UInt8(ascii: "\n"))
    static let exclamation = UInt16(UInt8(ascii: "!"))
    static let hash = UInt16(UInt8(ascii: "#"))
    static let greater = UInt16(UInt8(ascii: ">"))
    static let backslash = UInt16(UInt8(ascii: "\\"))
    static let backtick = UInt16(UInt8(ascii: "`"))
    static let tilde = UInt16(UInt8(ascii: "~"))
    static let asterisk = UInt16(UInt8(ascii: "*"))
    static let underscore = UInt16(UInt8(ascii: "_"))
    static let openBracket = UInt16(UInt8(ascii: "["))
    static let closeBracket = UInt16(UInt8(ascii: "]"))
    static let openParen = UInt16(UInt8(ascii: "("))
    static let closeParen = UInt16(UInt8(ascii: ")"))
    static let lowerH = UInt16(UInt8(ascii: "h"))

    var isBlank: Bool { self == .space || self == .tab }
    var isDigit: Bool { (48...57).contains(self) }

    /// Letters, digits and everything outside ASCII, so "ş" counts as part of a word.
    var isWordUnit: Bool {
        isDigit || (65...90).contains(self) || (97...122).contains(self) || self > 127
    }
}
