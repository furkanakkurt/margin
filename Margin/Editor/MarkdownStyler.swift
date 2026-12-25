import AppKit
import MarginCore

/// Styles paragraphs while TextKit lays them out. The attributes exist only in the displayed paragraph. The text
/// storage stays plain, so styling can't reach the saved file, the undo stack or the clipboard.
@MainActor
final class MarkdownStyler: NSObject, @preconcurrency NSTextContentStorageDelegate, @preconcurrency NSTextStorageDelegate {
    private(set) var lines = LineMap()
    var isEnabled = true
    var fontSize: CGFloat = 15
    /// Text below an edit whose styling changed because a code block opened or closed.
    private var staleRange: NSRange?

    var baseFont: NSFont { .systemFont(ofSize: fontSize) }

    var baseAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        let natural = baseFont.ascender - baseFont.descender + baseFont.leading
        paragraph.lineSpacing = max(0, (fontSize * 1.45 - natural).rounded())
        return [.font: baseFont, .foregroundColor: Palette.text, .paragraphStyle: paragraph]
    }

    func takeStaleRange() -> NSRange? {
        defer { staleRange = nil }
        return staleRange
    }

    func textStorage(
        _ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions,
        range: NSRange, changeInLength delta: Int
    ) {
        guard mask.contains(.editedCharacters),
              let changed = lines.update(storage.string as NSString, edited: range, delta: delta) else { return }
        staleRange = staleRange.map { NSUnionRange($0, changed) } ?? changed
    }

    func textContentStorage(_ content: NSTextContentStorage, textParagraphWith range: NSRange) -> NSTextParagraph? {
        guard isEnabled, let storage = content.textStorage, NSMaxRange(range) <= storage.length else { return nil }
        let line = lines.lineRange(at: range.location)
        guard line.location == range.location, line.length > 0, line.length <= range.length else { return nil }
        let units = Array((storage.string as NSString).substring(with: line).utf16)
        let spans = MarkdownSyntax.spans(in: units, from: lines.state(at: range.location))
        guard !spans.isEmpty else { return nil }

        let paragraph = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        for span in spans { apply(span, to: paragraph) }
        return NSTextParagraph(attributedString: paragraph)
    }

    private func apply(_ span: MarkdownSyntax.Span, to text: NSMutableAttributedString) {
        let range = NSRange(location: span.range.lowerBound, length: span.range.count)
        func color(_ color: NSColor) { text.addAttribute(.foregroundColor, value: color, range: range) }
        func font(_ font: NSFont) { text.addAttribute(.font, value: font, range: range) }

        switch span.style {
        case .heading(let level):
            let scale: [CGFloat] = [1.45, 1.3, 1.18, 1.08, 1, 1]
            font(.systemFont(ofSize: (fontSize * scale[level - 1]).rounded(), weight: .semibold))
        case .bold: addTrait(.boldFontMask, to: text, in: range)
        case .italic: addTrait(.italicFontMask, to: text, in: range)
        case .strikethrough:
            text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            color(Palette.muted)
        case .code, .codeBlock:
            font(.monospacedSystemFont(ofSize: (fontSize * 0.92).rounded(), weight: .regular))
            text.addAttribute(.backgroundColor, value: Palette.hover, range: range)
        case .frontmatter:
            font(.monospacedSystemFont(ofSize: (fontSize * 0.86).rounded(), weight: .regular))
            color(Palette.muted)
        case .quote, .delimiter, .url: color(Palette.muted)
        case .listMarker, .link, .wikilink: color(Palette.accent)
        case .taskMarker(let isDone): color(isDone ? Palette.muted : Palette.accent)
        }
    }

    private func addTrait(_ trait: NSFontTraitMask, to text: NSMutableAttributedString, in range: NSRange) {
        text.enumerateAttribute(.font, in: range) { value, part, _ in
            let font = NSFontManager.shared.convert(value as? NSFont ?? baseFont, toHaveTrait: trait)
            text.addAttribute(.font, value: font, range: part)
        }
    }
}
