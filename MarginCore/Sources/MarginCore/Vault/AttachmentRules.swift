import Foundation

/// Where the vault keeps attachments and how notes link to them, from the vault's Obsidian settings.
/// A vault without settings gets Obsidian's defaults.
public struct AttachmentRules: Equatable, Sendable {
    public enum LinkFormat: String, Sendable { case shortest, relative, absolute }

    /// `/` is the vault root. A path that starts with `./` is relative to the note's folder.
    private(set) var folder = "/"
    private(set) var usesMarkdownLinks = false
    private(set) var linkFormat = LinkFormat.shortest

    public init(settings: Data? = nil) {
        guard let settings, let values = try? JSONSerialization.jsonObject(with: settings) as? [String: Any] else { return }
        folder = values["attachmentFolderPath"] as? String ?? folder
        usesMarkdownLinks = values["useMarkdownLinks"] as? Bool ?? usesMarkdownLinks
        linkFormat = (values["newLinkFormat"] as? String).flatMap(LinkFormat.init) ?? linkFormat
    }

    /// Keeps the link settings, but saves every image in `folder`.
    public func saving(in folder: VaultPath) -> AttachmentRules {
        var rules = self
        rules.folder = folder.isRoot ? "/" : folder.string
        return rules
    }

    func folder(for note: VaultPath) -> VaultPath {
        let base = folder == "." || folder.hasPrefix("./") ? note.parent : .root
        return base.following(folder) ?? .root
    }

    /// The Markdown that shows `image` in `note`.
    public func embed(_ image: VaultPath, in note: VaultPath, listing: VaultListing) -> String {
        let target = switch linkFormat {
        case .absolute: image.string
        case .relative: Self.relativePath(to: image, from: note.parent)
        case .shortest: listing.images(named: image.name).contains { $0 != image } ? image.string : image.name
        }
        guard usesMarkdownLinks else { return "![[\(target)]]" }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "()"))
        return "![](\(target.addingPercentEncoding(withAllowedCharacters: allowed) ?? target))"
    }

    private static func relativePath(to image: VaultPath, from folder: VaultPath) -> String {
        let source = folder.components
        let target = image.components
        let shared = zip(source, target.dropLast()).prefix { $0 == $1 }.count
        return (Array(repeating: "..", count: source.count - shared) + target[shared...]).joined(separator: "/")
    }
}

extension VaultRoot {
    public static let maximumImageBytes = 50 * 1024 * 1024

    /// The settings are read for each paste, because Obsidian can change them at any time.
    public func attachmentRules() -> AttachmentRules {
        AttachmentRules(settings: obsidianSettings())
    }

    public func indentation() -> Indentation { Indentation(settings: obsidianSettings()) }

    private func obsidianSettings() -> Data? {
        VaultPath(".obsidian/app.json").flatMap { try? read($0).data }
    }

    /// Saves an image in the vault's attachment folder. A number is added when the name is taken.
    public func addImage(_ data: Data, named name: String, for note: VaultPath, rules: AttachmentRules) throws -> VaultPath {
        guard data.count <= Self.maximumImageBytes else { throw VaultError.imageTooLarge }
        let folder = rules.folder(for: note)
        try createFolders(to: folder)

        let name = ImageName.linkable(name)
        let dot = name.lastIndex(of: ".") ?? name.endIndex
        for number in 0..<1_000 {
            let candidate = number == 0 ? name : "\(name[..<dot]) \(number)\(name[dot...])"
            guard let path = folder.appending(candidate) else { break }
            do {
                try createCoordinated(path, contents: data)
                return path
            } catch VaultError.alreadyExists {}
        }
        throw VaultError.alreadyExists
    }

    public func readImage(_ path: VaultPath) throws -> Data {
        try Self.read(path.name, in: openFolder(path.parent), limit: Self.maximumImageBytes).data
    }
}
