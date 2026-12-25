import Foundation

/// Knows where each line starts and which code block, if any, is open there. An edit re-reads the touched lines and
/// continues only until the state agrees with what was known before.
public struct LineMap: Sendable {
    private var starts: [Int] = [0]
    private var states: [MarkdownSyntax.LineState] = [.documentStart]
    private var length = 0

    public init(_ text: NSString = "") {
        length = text.length
        var line = 0
        while let next = Self.nextLineStart(in: text, after: starts[line]) {
            states.append(MarkdownSyntax.state(after: Self.units(text, starts[line], next - 1), from: states[line]))
            starts.append(next)
            line += 1
        }
    }

    public func lineIndex(at offset: Int) -> Int {
        var low = 0
        var high = starts.count
        while low + 1 < high {
            let middle = (low + high) / 2
            if starts[middle] <= offset { low = middle } else { high = middle }
        }
        return low
    }

    public func state(at offset: Int) -> MarkdownSyntax.LineState { states[lineIndex(at: offset)] }

    /// The line that contains `offset`, without its line break.
    public func lineRange(at offset: Int) -> NSRange {
        let line = lineIndex(at: offset)
        let end = line + 1 < starts.count ? starts[line + 1] - 1 : length
        return NSRange(location: starts[line], length: end - starts[line])
    }

    /// Records an edit. `edited` is the new range and `delta` the change in length.
    /// Returns the text after `edited` whose highlighting changed because a code block opened or closed.
    public mutating func update(_ text: NSString, edited: NSRange, delta: Int) -> NSRange? {
        let first = lineIndex(at: edited.location)
        let oldEnd = edited.location + edited.length - delta
        var firstKept = first + 1
        while firstKept < starts.count, starts[firstKept] <= oldEnd { firstKept += 1 }

        var newStarts: [Int] = []
        var newStates: [MarkdownSyntax.LineState] = []
        var position = starts[first]
        var state = states[first]
        let newEnd = edited.location + edited.length
        while let next = Self.nextLineStart(in: text, after: position) {
            state = MarkdownSyntax.state(after: Self.units(text, position, next - 1), from: state)
            if next > newEnd { break }
            newStarts.append(next)
            newStates.append(state)
            position = next
        }
        starts.replaceSubrange((first + 1)..<firstKept, with: newStarts)
        states.replaceSubrange((first + 1)..<firstKept, with: newStates)
        length = text.length

        var line = first + 1 + newStarts.count
        for index in line..<max(line, starts.count) { starts[index] += delta }

        // `state` now holds the state at the first kept line. Carry it down until it matches.
        let changedFrom = line
        while line < starts.count, states[line] != state {
            states[line] = state
            let end = line + 1 < starts.count ? starts[line + 1] - 1 : length
            state = MarkdownSyntax.state(after: Self.units(text, starts[line], end), from: state)
            line += 1
        }
        guard line > changedFrom else { return nil }
        let end = line < starts.count ? starts[line] : length
        return NSRange(location: starts[changedFrom], length: end - starts[changedFrom])
    }

    private static func nextLineStart(in text: NSString, after start: Int) -> Int? {
        let rest = NSRange(location: start, length: text.length - start)
        let found = text.range(of: "\n", options: .literal, range: rest)
        return found.location == NSNotFound ? nil : found.location + 1
    }

    private static func units(_ text: NSString, _ start: Int, _ end: Int) -> [UInt16] {
        guard end > start else { return [] }
        return [UInt16](unsafeUninitializedCapacity: end - start) { buffer, count in
            text.getCharacters(buffer.baseAddress!, range: NSRange(location: start, length: end - start))
            count = end - start
        }
    }
}

extension LineMap: Equatable {}
