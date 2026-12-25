import AppKit
import ImageIO
import MarginCore

/// Reduced copies of the vault's images for the editor. Keeps the size of each image, so lines don't jump when
/// a picture is loaded again, but only the pictures that were drawn last.
@MainActor
final class ImageStore {
    /// The largest size on screen, in points.
    nonisolated static let maximumSize = CGSize(width: 720, height: 360)
    private static let maximumBytes = 20 * 1024 * 1024

    private enum Entry {
        case loading
        case loaded(CGSize)
        case unreadable
    }

    private struct Picture: @unchecked Sendable {
        let image: CGImage
        let size: CGSize
    }

    /// Called when an image was loaded or changed on disk.
    var onChange: ((VaultPath) -> Void)?

    private let root: VaultRoot
    private var entries: [VaultPath: Entry] = [:]
    /// Least recently drawn first.
    private var pictures: [(path: VaultPath, image: CGImage, lastUse: ContinuousClock.Instant)] = []
    private var lastLoad: Task<Void, Never>?

    init(root: VaultRoot) {
        self.root = root
    }

    /// The size in points, or nil while it isn't known or when the file can't be read.
    func size(of path: VaultPath) -> CGSize? {
        switch entries[path] {
        case .loaded(let size): return size
        case .loading, .unreadable: return nil
        case nil:
            load(path)
            return nil
        }
    }

    /// The picture, or nil while it is being loaded again.
    func picture(for path: VaultPath) -> CGImage? {
        if let index = pictures.firstIndex(where: { $0.path == path }) {
            var picture = pictures.remove(at: index)
            picture.lastUse = .now
            pictures.append(picture)
            return picture.image
        }
        if case .loaded = entries[path] { load(path) }
        return nil
    }

    /// Frees the pictures while the panel is hidden.
    func removePictures() {
        pictures = []
    }

    /// Reads the files again that another app changed. Nil means that any file may have changed.
    /// The known size stays in use until then, so the text below doesn't move.
    func filesChanged(_ paths: Set<VaultPath>?) {
        for (path, entry) in entries where paths?.contains(path) ?? true {
            if case .unreadable = entry { entries[path] = nil }
            pictures.removeAll { $0.path == path }
            onChange?(path)
        }
    }

    /// Loads one image at a time, because a large photo needs much memory while it is reduced.
    private func load(_ path: VaultPath) {
        if entries[path] == nil { entries[path] = .loading }
        let previous = lastLoad
        lastLoad = Task { [weak self, root] in
            await previous?.value
            guard let self, !pictures.contains(where: { $0.path == path }) else { return }
            let picture = try? await root.run { Self.reduce(try $0.readImage(path)) }
            entries[path] = picture.map { .loaded($0.size) } ?? .unreadable
            if let picture { keep(picture.image, for: path) }
            onChange?(path)
        }
    }

    private func keep(_ image: CGImage, for path: VaultPath) {
        pictures.append((path, image, .now))
        var bytes = pictures.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
        // Pictures in use a moment ago are probably visible. Without them, each load would start the next one.
        let recent = ContinuousClock.now - .milliseconds(500)
        while bytes > Self.maximumBytes, let first = pictures.first, first.lastUse < recent {
            let oldest = pictures.removeFirst().image
            bytes -= oldest.bytesPerRow * oldest.height
        }
    }

    private nonisolated static func reduce(_ data: Data) -> Picture? {
        let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, noCache),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, noCache) as? [CFString: Any],
              var width = info[kCGImagePropertyPixelWidth] as? CGFloat,
              var height = info[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 else { return nil }
        // Orientations 5 to 8 are turned by 90 degrees.
        if let orientation = info[kCGImagePropertyOrientation] as? Int, orientation >= 5 { swap(&width, &height) }
        // macOS marks screenshots from a Retina display with 144 dpi.
        let scale: CGFloat = (info[kCGImagePropertyDPIWidth] as? CGFloat).map { $0 >= 143 && $0 <= 145 } == true ? 2 : 1
        let size = CGSize(width: width / scale, height: height / scale)

        let ratio = min(1, maximumSize.width * 2 / width, maximumSize.height * 2 / height)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, (max(width, height) * ratio).rounded(.up)),
        ]
        // Drawn into sRGB here, because the panel would otherwise convert the colors each time it draws.
        guard let reduced = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let context = CGContext(
                  data: nil, width: reduced.width, height: reduced.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.draw(reduced, in: CGRect(x: 0, y: 0, width: reduced.width, height: reduced.height))
        return context.makeImage().map { Picture(image: $0, size: size) }
    }
}
