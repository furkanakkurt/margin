import AppKit
import ImageIO
import MarginCore
import UniformTypeIdentifiers

/// An image on the clipboard: a copied file, or the image itself, as from a screenshot or a browser.
enum PastedImage: Sendable {
    case file(URL)
    case data(Data, fileExtension: String)

    static let types: [NSPasteboard.PasteboardType] = [.png, jpeg, .tiff, .fileURL]
    private static let jpeg = NSPasteboard.PasteboardType(UTType.jpeg.identifier)

    static func read(from board: NSPasteboard) -> [PastedImage] {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard files.isEmpty else { return files.filter { ImageName.isImage($0.lastPathComponent) }.map(PastedImage.file) }
        // Office apps add a picture of the text they copy. Safari adds the address of the image as text.
        if let text = board.string(forType: .string), !text.isEmpty, text != board.string(forType: .URL) { return [] }

        if let png = board.data(forType: .png) { return [.data(png, fileExtension: "png")] }
        if let jpeg = board.data(forType: jpeg) { return [.data(jpeg, fileExtension: "jpg")] }
        if let tiff = board.data(forType: .tiff) { return [.data(tiff, fileExtension: "tiff")] }
        return []
    }

    /// Blocks while it reads the file or converts the image.
    func contents(pastedAt date: Date) throws -> (name: String, data: Data) {
        switch self {
        case .file(let url):
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= VaultRoot.maximumImageBytes else { throw VaultError.imageTooLarge }
            return (url.lastPathComponent, try Data(contentsOf: url))
        case .data(let data, "tiff"):
            return (ImageName.pasted(at: date, fileExtension: "png"), try Self.png(fromTIFF: data))
        case .data(let data, let fileExtension):
            return (ImageName.pasted(at: date, fileExtension: fileExtension), data)
        }
    }

    /// The clipboard's TIFF is not compressed, and Obsidian doesn't show TIFF files.
    private static func png(fromTIFF data: Data) throws -> Data {
        let output = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw VaultError.notRegularFile
        }
        CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        guard CGImageDestinationFinalize(destination) else { throw VaultError.notRegularFile }
        return output as Data
    }
}
