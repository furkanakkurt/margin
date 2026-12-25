import Foundation

/// Ranks paths against typed text: exact file name, then prefix, then substring, then letters in order.
public struct PathSearch: Sendable {
    private struct Candidate: Sendable {
        let path: VaultPath
        let name: [UInt8]
        let full: [UInt8]
    }

    public static let resultLimit = 50
    private let candidates: [Candidate]

    public init(paths: [VaultPath]) {
        candidates = paths.map { path in
            Candidate(path: path, name: Self.fold(path.title), full: Self.fold(path.linkTarget))
        }
    }

    /// Case and accents are ignored for matching. The Turkish dotless i has no decomposition, so it is mapped by hand.
    public static func fold(_ text: String) -> [UInt8] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return Array(folded.replacingOccurrences(of: "ı", with: "i").utf8)
    }

    /// `recent` lists the most recently used path first. With an empty query it leads the results.
    public func matches(for query: String, recent: [VaultPath] = [], limit: Int = resultLimit) -> [VaultPath] {
        let recency = Dictionary(zip(recent, 0...), uniquingKeysWith: { first, _ in first })
        let needle = Self.fold(NoteName.removingExtension(query.trimmingCharacters(in: .whitespaces)))

        let scored = candidates.compactMap { candidate -> (rank: Int, recency: Int, path: VaultPath)? in
            guard let rank = needle.isEmpty ? 0 : Self.rank(candidate, needle) else { return nil }
            return (rank, recency[candidate.path] ?? .max, candidate.path)
        }
        return scored
            .smallest(limit) { a, b in
                if a.rank != b.rank { return a.rank < b.rank }
                if a.recency != b.recency { return a.recency < b.recency }
                return a.path.string.localizedStandardCompare(b.path.string) == .orderedAscending
            }
            .map(\.path)
    }

    private static func rank(_ candidate: Candidate, _ needle: [UInt8]) -> Int? {
        if candidate.name == needle || candidate.full == needle { return 0 }
        if candidate.name.starts(with: needle) { return 1 }
        if contains(candidate.name, needle) { return 2 }
        if contains(candidate.full, needle) { return 3 }
        if isSubsequence(needle, of: candidate.name) { return 4 }
        if isSubsequence(needle, of: candidate.full) { return 5 }
        return nil
    }

    private static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        haystack.withUnsafeBytes { hay in
            needle.withUnsafeBytes { memmem(hay.baseAddress, hay.count, $0.baseAddress, $0.count) != nil }
        }
    }

    private static func isSubsequence(_ needle: [UInt8], of haystack: [UInt8]) -> Bool {
        var position = 0
        for byte in haystack where position < needle.count && byte == needle[position] { position += 1 }
        return position == needle.count
    }
}

private extension Array {
    /// The first `count` elements in sorted order, without sorting the rest.
    func smallest(_ count: Int, by areInOrder: (Element, Element) -> Bool) -> [Element] {
        var kept: [Element] = []
        kept.reserveCapacity(count + 1)
        for element in self {
            if kept.count == count, let last = kept.last, !areInOrder(element, last) { continue }
            var low = 0
            var high = kept.count
            while low < high {
                let middle = (low + high) / 2
                if areInOrder(element, kept[middle]) { high = middle } else { low = middle + 1 }
            }
            kept.insert(element, at: low)
            if kept.count > count { kept.removeLast() }
        }
        return kept
    }
}
