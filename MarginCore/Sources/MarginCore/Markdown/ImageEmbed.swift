import Foundation

/// An image in a note: `![[photo.png]]`, `![[photo.png|300]]` or `![text](photo.png)`.
public struct ImageEmbed: Equatable, Sendable {
    public let target: String
    /// Width in points that the note asks for.
    public let width: Int?
    /// Position in the line, with the exclamation mark.
    public let range: Range<Int>

    /// The local images of one line. `spans` are the line's highlighted parts, so code is already left out.
    public static func embeds(in line: [UInt16], spans: [MarkdownSyntax.Span]) -> [ImageEmbed] {
        spans.compactMap { span in
            let start = span.range.lowerBound
            guard start > 0, line[start - 1] == .exclamation, start < 2 || line[start - 2] != .backslash else { return nil }
            func text(_ range: Range<Int>) -> String { String(decoding: line[range], as: UTF16.self) }

            switch span.style {
            case .wikilink:
                let parts = text((start + 2)..<(span.range.upperBound - 2)).split(separator: "|", omittingEmptySubsequences: false)
                return ImageEmbed(String(parts[0]), size: parts.count > 1 ? parts.last : nil, range: (start - 1)..<span.range.upperBound)
            case .link:
                guard let url = spans.first(where: { $0.style == .url && $0.range.lowerBound == span.range.upperBound }) else { return nil }
                let label = text((start + 1)..<(span.range.upperBound - 1)).split(separator: "|")
                let destination = destination(in: text((url.range.lowerBound + 1)..<(url.range.upperBound - 1)))
                return ImageEmbed(destination, size: label.last, range: (start - 1)..<url.range.upperBound)
            default:
                return nil
            }
        }
    }

    private init?(_ target: String, size: Substring?, range: Range<Int>) {
        let target = target.trimmingCharacters(in: .whitespaces)
        guard ImageName.isImage(target), !target.contains("://") else { return nil }
        self.target = target
        self.range = range
        width = size.flatMap { $0.split(separator: "x").first }.flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Drops the angle brackets and the title that Markdown allows around a destination.
    private static func destination(in text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("<"), let end = text.firstIndex(of: ">") {
            text = String(text[text.index(after: text.startIndex)..<end])
        } else if let title = text.range(of: " \"") {
            text = String(text[..<title.lowerBound])
        }
        return text.removingPercentEncoding ?? text
    }

    /// The image file that `target` names: from the vault root, then from the note's folder, then by name anywhere.
    public static func resolve(_ target: String, from note: VaultPath, in listing: VaultListing) -> VaultPath? {
        let candidates = listing.images(named: target.split(separator: "/").last.map(String.init) ?? "")
        guard !candidates.isEmpty else { return nil }
        let wanted = [VaultPath.root, note.parent].compactMap { $0.following(target)?.string.lowercased() }
        for path in wanted {
            if let match = candidates.first(where: { $0.string.lowercased() == path }) { return match }
        }
        let suffix = "/" + target.lowercased()
        return candidates.first { ("/" + $0.string.lowercased()).hasSuffix(suffix) }
    }
}

public enum ImageName {
    // SVG is missing on purpose: it can hold scripts and links to other servers.
    private static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff", "bmp", "avif"]

    public static func isImage(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return extensions.contains(name[name.index(after: dot)...].lowercased())
    }

    /// The name Obsidian gives to an image from the clipboard.
    public static func pasted(at date: Date, fileExtension: String) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMddHHmmss"
        return "Pasted image \(format.string(from: date)).\(fileExtension)"
    }

    /// Replaces the characters that would end a link early or that Obsidian doesn't allow in names.
    static func linkable(_ name: String) -> String {
        let safe = String(name.map { "[]#^|\\/:".contains($0) || $0.isNewline ? "-" : $0 })
        return safe.hasPrefix(".") ? "Image" + safe : safe
    }
}

extension VaultPath {
    /// Follows a relative path that may contain `.` and `..`. Returns nil when it leaves the vault.
    func following(_ relative: String) -> VaultPath? {
        var parts = components
        for part in relative.split(separator: "/") where part != "." {
            if part != ".." {
                parts.append(String(part))
            } else if parts.popLast() == nil {
                return nil
            }
        }
        return VaultPath(parts.joined(separator: "/"))
    }
}
