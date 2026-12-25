import AppKit
import MarginCore

/// A paragraph that shows images above its text.
final class ImageParagraph: NSTextParagraph {
    struct Image {
        let path: VaultPath
        let size: CGSize
        let width: Int?
    }

    let images: [Image]
    let store: ImageStore

    init(attributedString: NSAttributedString, images: [Image], store: ImageStore) {
        self.images = images
        self.store = store
        super.init(attributedString: attributedString)
    }
}

/// Draws the images in the top margin. Below the text they would also be below the empty last line of a note,
/// so the cursor would jump above the image after Return.
final class ImageFragment: NSTextLayoutFragment {
    private static let spacing: CGFloat = 8

    private var paragraph: ImageParagraph? { textElement as? ImageParagraph }

    private var frames: [(image: ImageParagraph.Image, frame: CGRect)] {
        let available = min(textLayoutManager?.textContainer?.size.width ?? 0, ImageStore.maximumSize.width)
        var top = Self.spacing
        return (paragraph?.images ?? []).map { image in
            let width = min(image.width.map(CGFloat.init) ?? image.size.width, available)
            let scale = min(width / image.size.width, ImageStore.maximumSize.height / image.size.height)
            let frame = CGRect(x: 0, y: top, width: image.size.width * scale, height: image.size.height * scale).integral
            top = frame.maxY + Self.spacing
            return (image, frame)
        }
    }

    override var topMargin: CGFloat { (frames.last?.frame.maxY ?? 0) + Self.spacing }

    override var renderingSurfaceBounds: CGRect {
        frames.reduce(super.renderingSurfaceBounds) { $0.union($1.frame) }
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        guard let store = paragraph?.store else { return }
        for (image, frame) in frames {
            let target = frame.offsetBy(dx: point.x, dy: point.y)
            let outline = CGPath(roundedRect: target, cornerWidth: min(6, target.width / 2), cornerHeight: min(6, target.height / 2), transform: nil)
            context.saveGState()
            context.addPath(outline)
            // TextKit draws on the main thread.
            if let picture = MainActor.assumeIsolated({ store.picture(for: image.path) }) {
                context.clip()
                context.translateBy(x: target.minX, y: target.maxY)
                context.scaleBy(x: 1, y: -1)
                context.interpolationQuality = .high
                context.draw(picture, in: CGRect(origin: .zero, size: target.size))
            } else {
                context.setFillColor(Palette.hover.cgColor)
                context.fillPath()
            }
            context.restoreGState()
        }
    }
}
