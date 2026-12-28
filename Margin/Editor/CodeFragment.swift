import AppKit
import MarginCore

/// One line of a code block.
final class CodeParagraph: NSTextParagraph {
    let edges: MarkdownSyntax.BlockEdges

    init(attributedString: NSAttributedString, edges: MarkdownSyntax.BlockEdges) {
        self.edges = edges
        super.init(attributedString: attributedString)
    }
}

/// Fills the whole width behind a line of code. A background color in the text would end where the text ends, so a
/// block would look like separate strips and empty lines would have no background.
final class CodeFragment: NSTextLayoutFragment {
    private static let radius: CGFloat = 6
    private static let padding: CGFloat = 8

    private var edges: MarkdownSyntax.BlockEdges { (textElement as? CodeParagraph)?.edges ?? [] }

    /// The filled area, relative to the fragment.
    var background: CGRect {
        let frame = layoutFragmentFrame
        // The empty last line of a note belongs to the fragment above it, but not to a block that ended there.
        let last = textLineFragments.last
        let hasEmptyLine = textLineFragments.count > 1 && last?.characterRange.length == 0
        let height = hasEmptyLine && edges.contains(.bottom) ? last?.typographicBounds.minY ?? frame.height : frame.height
        // Neighbors round the edge they share to the same pixel, so no line shows between them.
        let top = frame.minY.rounded()
        return CGRect(
            x: -frame.minX - Self.padding, y: top - frame.minY,
            width: (textLayoutManager?.textContainer?.size.width ?? frame.width) + 2 * Self.padding,
            height: (frame.minY + height).rounded() - top
        )
    }

    override var renderingSurfaceBounds: CGRect { super.renderingSurfaceBounds.union(background) }

    override func draw(at point: CGPoint, in context: CGContext) {
        let area = background.offsetBy(dx: point.x, dy: point.y)
        // Corners that must stay square are moved outside the clipped area.
        var shape = area
        if !edges.contains(.top) { shape = shape.union(area.offsetBy(dx: 0, dy: -Self.radius)) }
        if !edges.contains(.bottom) { shape = shape.union(area.offsetBy(dx: 0, dy: Self.radius)) }
        let radius = min(Self.radius, shape.height / 2)
        context.saveGState()
        context.clip(to: area)
        context.addPath(CGPath(roundedRect: shape, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(Palette.hover.cgColor)
        context.fillPath()
        context.restoreGState()
        super.draw(at: point, in: context)
    }
}
