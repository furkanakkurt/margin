import Foundation

public struct WikiLink: Equatable, Sendable {
    /// Text between `[[` and the first `|`, `#` or `]]`.
    public let target: String
    public let range: NSRange

    public enum Resolution: Equatable, Sendable {
        case note(VaultPath)
        case ambiguous([VaultPath])
        case missing
    }

    public struct Completion: Equatable, Sendable {
        public let query: String
        /// The target typed so far, including the part after the cursor. An alias or heading is left out.
        public let range: NSRange
        public let isClosed: Bool
    }

    /// The link that contains `offset` in a line starting at `lineStart`.
    public static func link(in line: String, lineStart: Int, at offset: Int) -> WikiLink? {
        let units = Array(line.utf16)
        for span in MarkdownSyntax.spans(in: units, from: .text) where span.style == .wikilink {
            let range = NSRange(location: lineStart + span.range.lowerBound, length: span.range.count)
            guard offset >= range.location, offset < NSMaxRange(range) else { continue }
            let inner = units[(span.range.lowerBound + 2)..<(span.range.upperBound - 2)]
            let target = inner.prefix { !stopsTarget($0) }
            return WikiLink(target: String(decoding: target, as: UTF16.self).trimmingCharacters(in: .whitespaces), range: range)
        }
        return nil
    }

    /// Whether the cursor is inside an unfinished target such as `[[Not|` or `[[Not|e#Heading]]`.
    public static func completion(in line: String, lineStart: Int, cursor: Int) -> Completion? {
        let units = Array(line.utf16)
        let position = cursor - lineStart
        guard position >= 2, position <= units.count else { return nil }

        var open = position
        while open >= 2, !(units[open - 1] == .openBracket && units[open - 2] == .openBracket) {
            if stopsTarget(units[open - 1]) || units[open - 1] == .openBracket { return nil }
            open -= 1
        }
        guard open >= 2, !isInsideCode(units, at: open - 2) else { return nil }

        let rest = units[position...]
        let tail = rest.prefix { !stopsTarget($0) && $0 != .openBracket }
        let isClosed = closesLink(units[tail.endIndex...])
        let end = isClosed ? tail.endIndex : position
        return Completion(
            query: String(decoding: units[open..<position], as: UTF16.self),
            range: NSRange(location: lineStart + open, length: end - open),
            isClosed: isClosed
        )
    }

    private static func stopsTarget(_ unit: UInt16) -> Bool {
        unit == .closeBracket || unit == .hash || unit == UInt16(UInt8(ascii: "|"))
    }

    private static func closesLink(_ rest: ArraySlice<UInt16>) -> Bool {
        guard let close = rest.firstIndex(of: .closeBracket), close + 1 < rest.endIndex,
              rest[close + 1] == .closeBracket else { return false }
        return !rest[..<close].contains(.openBracket)
    }

    private static func isInsideCode(_ line: [UInt16], at index: Int) -> Bool {
        MarkdownSyntax.spans(in: line, from: .text).contains { $0.style == .code && $0.range.contains(index) }
            || line[..<index].filter { $0 == .backtick }.count % 2 == 1
    }

    /// The shortest target that names `path` alone: the bare title when it is unique, otherwise the full path.
    public static func target(for path: VaultPath, in listing: VaultListing) -> String {
        let key = PathSearch.fold(path.title)
        let sameTitle = listing.notes.lazy.filter { PathSearch.fold($0.path.title) == key }.prefix(2)
        return sameTitle.count > 1 ? path.linkTarget : path.title
    }

    /// Exact path first, then file name anywhere in the vault. Case is ignored, as in Obsidian.
    public static func resolve(_ target: String, in listing: VaultListing) -> Resolution {
        let wanted = NoteName.removingExtension(target).lowercased()
        guard !wanted.isEmpty else { return .missing }
        if let exact = listing.notes.first(where: { $0.path.linkTarget.lowercased() == wanted }) {
            return .note(exact.path)
        }
        let matches = listing.notes.map(\.path).filter { path in
            let full = path.linkTarget.lowercased()
            return full.hasSuffix("/" + wanted)
        }
        switch matches.count {
        case 0: return .missing
        case 1: return .note(matches[0])
        default: return .ambiguous(matches)
        }
    }
}

public enum ObsidianLink {
    /// `obsidian://open?path=…` with the absolute path encoded as one query value.
    public static func open(_ file: URL) -> URL? {
        var components = URLComponents()
        components.scheme = "obsidian"
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "path", value: file.path)]
        return components.url
    }
}
