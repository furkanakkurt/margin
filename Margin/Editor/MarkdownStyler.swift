import AppKit
import MarginCore

/// Styles paragraphs while TextKit lays them out. The attributes exist only in the displayed paragraph. The text
/// storage stays plain, so styling, bullets and images can't reach the saved file, the undo stack or the clipboard.
@MainActor
final class MarkdownStyler: NSObject, @preconcurrency NSTextContentStorageDelegate, @preconcurrency NSTextStorageDelegate,
    @preconcurrency NSTextLayoutManagerDelegate {
    private(set) var lines = LineMap()
    var isEnabled = true
    var fontSize: CGFloat = 15
    var images: ImageStore?
    /// Finds the file of an embed. The answer depends on the folder of the note.
    var resolveImage: ((String) -> VaultPath?)?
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
        guard line.location == range.location, range.length > 0, line.length <= range.length else { return nil }
        let units = Array((storage.string as NSString).substring(with: line).utf16)
        let state = lines.state(at: range.location)
        if let edges = MarkdownSyntax.codeBlockEdges(of: units, from: state) {
            return codeParagraph(storage.attributedSubstring(from: range), edges: edges)
        }
        let spans = MarkdownSyntax.spans(in: units, from: state)
        guard !spans.isEmpty else { return nil }

        let paragraph = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        for span in spans { apply(span, to: paragraph) }
        showBullet(in: paragraph, spans: spans)
        if spans.contains(where: { $0.style == .listMarker }) {
            alignWrappedLines(of: paragraph, at: MarkdownSyntax.contentStart(of: units))
        }
        let shown = showImages(in: paragraph, line: units, spans: spans)
        guard let images, !shown.isEmpty else { return NSTextParagraph(attributedString: paragraph) }
        return ImageParagraph(attributedString: paragraph, images: shown, store: images)
    }

    func textLayoutManager(
        _ manager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in element: NSTextElement
    ) -> NSTextLayoutFragment {
        switch element {
        case is ImageParagraph: ImageFragment(textElement: element, range: element.elementRange)
        case is CodeParagraph: CodeFragment(textElement: element, range: element.elementRange)
        default: NSTextLayoutFragment(textElement: element, range: element.elementRange)
        }
    }

    private var codeFont: NSFont { .monospacedSystemFont(ofSize: (fontSize * 0.92).rounded(), weight: .regular) }

    private func codeParagraph(_ line: NSAttributedString, edges: MarkdownSyntax.BlockEdges) -> NSTextParagraph {
        let text = NSMutableAttributedString(attributedString: line)
        // This includes the line break, so empty lines are as high as the others.
        text.addAttributes(
            [.font: codeFont, .foregroundColor: edges.isEmpty ? Palette.text : Palette.muted],
            range: NSRange(location: 0, length: text.length)
        )
        return CodeParagraph(attributedString: text, edges: edges)
    }

    /// Tasks keep their marker, because `[ ]` already shows what they are.
    private func showBullet(in text: NSMutableAttributedString, spans: [MarkdownSyntax.Span]) {
        guard let marker = spans.first(where: { $0.style == .listMarker }), marker.range.count == 1,
              !spans.contains(where: { if case .taskMarker = $0.style { true } else { false } }) else { return }
        // One character for one character, so the positions still match the note.
        let range = NSRange(location: marker.range.lowerBound, length: 1)
        text.replaceCharacters(in: range, with: "•")
        // The bullet of the regular weight is hard to see.
        text.addAttribute(.font, value: NSFont.systemFont(ofSize: fontSize, weight: .black), range: range)
    }

    /// Wrapped lines of a list item start under its text, not under its marker.
    private func alignWrappedLines(of text: NSMutableAttributedString, at contentStart: Int) {
        guard let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
              let aligned = style.mutableCopy() as? NSMutableParagraphStyle else { return }
        let marker = text.attributedSubstring(from: NSRange(location: 0, length: contentStart))
        // Very deep items keep room for their text in the smallest window.
        aligned.headIndent = min(marker.size().width, 160)
        text.addAttribute(.paragraphStyle, value: aligned, range: NSRange(location: 0, length: text.length))
    }

    func images(in line: String) -> [VaultPath] {
        let units = Array(line.utf16)
        return ImageEmbed.embeds(in: units, spans: MarkdownSyntax.spans(in: units, from: .text)).compactMap { resolveImage?($0.target) }
    }

    /// Returns the images to draw. Their links become as quiet as a caption.
    private func showImages(
        in text: NSMutableAttributedString, line: [UInt16], spans: [MarkdownSyntax.Span]
    ) -> [ImageParagraph.Image] {
        guard let images, let resolveImage else { return [] }
        return ImageEmbed.embeds(in: line, spans: spans).compactMap { embed in
            guard let path = resolveImage(embed.target), let size = images.size(of: path) else { return nil }
            text.addAttribute(.foregroundColor, value: Palette.muted, range: NSRange(location: embed.range.lowerBound, length: embed.range.count))
            return ImageParagraph.Image(path: path, size: size, width: embed.width)
        }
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
        case .code:
            font(codeFont)
            text.addAttribute(.backgroundColor, value: Palette.hover, range: range)
        case .codeBlock: break // Has its own paragraph.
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
