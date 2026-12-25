import Foundation

/// A location relative to the vault root. It can never be absolute or climb out of the root.
/// The empty path is the root folder itself.
public struct VaultPath: Hashable, Sendable, Codable, CustomStringConvertible {
    public let string: String

    public static let root = VaultPath(unchecked: "")

    public init?(_ string: String) {
        guard !string.isEmpty else {
            self = .root
            return
        }
        let parts = string.split(separator: "/", omittingEmptySubsequences: false)
        let isValid = parts.allSatisfy { part in
            !part.isEmpty && part != "." && part != ".." && !part.utf8.contains(0)
        }
        guard isValid else { return nil }
        self.string = string
    }

    init(unchecked string: String) {
        self.string = string
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let path = VaultPath(raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Path leaves the vault")
        }
        self = path
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(string)
    }

    public var isRoot: Bool { string.isEmpty }
    public var components: [String] { string.split(separator: "/").map(String.init) }
    public var description: String { string }

    public var name: String {
        guard let slash = string.lastIndex(of: "/") else { return string }
        return String(string[string.index(after: slash)...])
    }

    /// File name without its `.md` suffix.
    public var title: String { NoteName.removingExtension(name) }

    public var parent: VaultPath {
        guard let slash = string.lastIndex(of: "/") else { return .root }
        return VaultPath(unchecked: String(string[..<slash]))
    }

    public func appending(_ name: String) -> VaultPath? {
        VaultPath(isRoot ? name : string + "/" + name)
    }

    /// Path without the `.md` suffix, as used inside wikilinks.
    public var linkTarget: String { NoteName.removingExtension(string) }
}
