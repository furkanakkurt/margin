import CryptoKit
import Darwin
import Foundation

/// The device and inode pair that names a file independently of its path.
public struct FileIdentity: Hashable, Sendable, Codable {
    public let device: Int32
    public let inode: UInt64

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
    }
}

public struct FileSnapshot: Sendable, Equatable {
    public let data: Data
    public let identity: FileIdentity
    public let modified: Date
    public let isWritable: Bool
}

/// Descriptor-relative access to one vault. Every operation walks down from the root without following
/// symbolic links, so a component swapped for a link between two calls can't redirect a write.
public struct VaultRoot: Sendable {
    public let url: URL
    public let id: String
    /// False on volumes such as ExFAT and HFS+, which can't swap two files in one step.
    public let canReplaceSafely: Bool
    private let identity: FileIdentity

    /// `url` may contain links (for example /tmp); they are resolved once, here.
    public init(url: URL) throws(VaultError) {
        guard let resolved = realpath(url.path, nil) else { throw .last }
        defer { free(resolved) }
        let path = String(cString: resolved)
        let folder = try Descriptor(raw: open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC))
        let info = try folder.status()
        self.url = URL(fileURLWithPath: path, isDirectory: true)
        identity = FileIdentity(info)

        let values = try? self.url.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeSupportsSwapRenamingKey])
        canReplaceSafely = values?.volumeSupportsSwapRenaming ?? false
        let volume = values?.volumeUUIDString
        id = String(Digest(of: Data("\(volume ?? path)/\(info.st_ino)".utf8)).hex.prefix(32))
    }

    public func url(for path: VaultPath) -> URL {
        path.isRoot ? url : url.appending(path: path.string, directoryHint: .inferFromPath)
    }

    /// Maps an absolute URL back into the vault, or nil when it lies outside.
    public func path(for target: URL) -> VaultPath? {
        let base = url.path.hasSuffix("/") ? url.path : url.path + "/"
        var full = target.path
        if !full.hasPrefix(base), let parent = realpath(target.deletingLastPathComponent().path, nil) {
            full = String(cString: parent) + "/" + target.lastPathComponent
            free(parent)
        }
        if full + "/" == base { return .root }
        guard full.hasPrefix(base) else { return nil }
        return VaultPath(String(full.dropFirst(base.count)))
    }

    // MARK: Reading

    public func read(_ path: VaultPath) throws(VaultError) -> FileSnapshot {
        let folder = try openFolder(path.parent)
        return try Self.read(path.name, in: folder)
    }

    static func read(
        _ name: String, in folder: borrowing Descriptor, limit: Int = NoteFormat.maximumBytes
    ) throws(VaultError) -> FileSnapshot {
        try requireReadable(try folder.entryStatus(name), limit: limit)
        let file = try folder.openFile(name)
        let info = try file.status()
        try requireReadable(info, limit: limit)
        let data = try file.readAll(limit: limit)
        return FileSnapshot(
            data: data,
            identity: FileIdentity(info),
            modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)),
            isWritable: info.st_nlink == 1 && faccessat(folder.raw, name, W_OK, 0) == 0
        )
    }

    private static func requireReadable(_ info: stat, limit: Int) throws(VaultError) {
        switch info.st_mode & S_IFMT {
        case S_IFREG: break
        case S_IFLNK: throw .symbolicLink
        default: throw .notRegularFile
        }
        // Reading a dataless file would make the system download it.
        if info.st_flags & UInt32(SF_DATALESS) != 0 { throw .notDownloaded }
        if info.st_size > limit { throw .tooLarge }
    }

    /// True when the name is taken according to the volume's own case and Unicode rules.
    public func exists(_ path: VaultPath) throws(VaultError) -> Bool {
        if path.isRoot { return true }
        do throws(VaultError) {
            _ = try openFolder(path.parent).entryStatus(path.name)
            return true
        } catch .notFound {
            return false
        }
    }

    public func checkAvailable() throws(VaultError) {
        _ = try openRoot()
    }

    // MARK: Creating

    /// Creates a file only if the name is free. The file appears with its full contents or not at all.
    public func create(_ path: VaultPath, contents: Data) throws(VaultError) {
        let folder = try openFolder(path.parent)
        let staging = StagedName()
        do throws(VaultError) {
            let file = try folder.createFile(staging.partial, mode: 0o644)
            try file.writeAll(contents)
            try file.flushToDisk()
            try folder.rename(staging.partial, to: path.name, flags: UInt32(RENAME_EXCL))
        } catch {
            try? folder.unlink(staging.partial)
            throw error
        }
        try? folder.flushToDisk()
    }

    public func createFolder(_ path: VaultPath) throws(VaultError) {
        let parent = try openFolder(path.parent)
        guard mkdirat(parent.raw, path.name, 0o755) == 0 else { throw .last }
    }

    /// Creates each missing folder on the way to `path`.
    public func createFolders(to path: VaultPath) throws(VaultError) {
        var current = VaultPath.root
        for component in path.components {
            guard let next = current.appending(component) else { throw .notFound }
            do throws(VaultError) {
                try createFolder(next)
            } catch .alreadyExists {}
            current = next
        }
    }

    // MARK: Folders

    func openRoot() throws(VaultError) -> Descriptor {
        let folder: Descriptor
        do throws(VaultError) {
            folder = try Descriptor(raw: open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC))
        } catch {
            throw error == .permissionDenied ? .permissionDenied : .vaultUnavailable
        }
        // A different folder at the same path (a remounted or replaced volume) isn't this vault.
        guard FileIdentity(try folder.status()).inode == identity.inode else { throw .vaultUnavailable }
        return folder
    }

    func openFolder(_ path: VaultPath) throws(VaultError) -> Descriptor {
        var folder = try openRoot()
        for component in path.components {
            folder = try folder.openFolder(component)
        }
        return folder
    }
}

/// Names for a file while it is being written. The suffix records how far the transaction got, so a file left
/// behind by a crash can be judged from its name alone.
struct StagedName {
    static let prefix = ".margin-"
    let id: String

    init(id: String = UUID().uuidString) {
        self.id = id
    }

    /// Being written. Never visible under the note's name, so it is safe to delete.
    var partial: String { Self.prefix + id + ".partial" }
    /// Complete. After the swap it holds the displaced file, so its bytes must be compared before deletion.
    var complete: String { Self.prefix + id + ".swap" }
}
