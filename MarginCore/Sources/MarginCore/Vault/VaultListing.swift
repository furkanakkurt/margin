import Darwin
import Foundation

public struct VaultEntry: Hashable, Sendable {
    public let path: VaultPath
    public let inode: UInt64

    public init(path: VaultPath, inode: UInt64) {
        self.path = path
        self.inode = inode
    }
}

/// The folders, notes and images of a vault at one moment. Holds paths only, never file contents.
public struct VaultListing: Sendable {
    public struct Folder: Sendable {
        public var folders: [VaultPath] = []
        public var notes: [VaultPath] = []
    }

    public let notes: [VaultEntry]
    public let folders: [VaultPath]
    private let children: [VaultPath: Folder]
    private let images: [String: [VaultPath]]

    public static let empty = VaultListing(notes: [], folders: [])

    public init(notes: [VaultEntry], folders: [VaultPath], images: [VaultPath] = []) {
        var children: [VaultPath: Folder] = [.root: Folder()]
        for folder in folders { children[folder.parent, default: Folder()].folders.append(folder) }
        for note in notes { children[note.path.parent, default: Folder()].notes.append(note.path) }
        for key in children.keys {
            children[key]!.folders.sort(by: Self.naturalOrder)
            children[key]!.notes.sort(by: Self.naturalOrder)
        }
        self.notes = notes
        self.folders = folders.sorted { $0.string.localizedStandardCompare($1.string) == .orderedAscending }
        self.children = children
        self.images = Dictionary(grouping: images) { $0.name.lowercased() }
    }

    private static func naturalOrder(_ a: VaultPath, _ b: VaultPath) -> Bool {
        a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    public func contents(of folder: VaultPath) -> Folder { children[folder] ?? Folder() }

    /// Images with this file name in any folder. Case is ignored, as in Obsidian.
    public func images(named name: String) -> [VaultPath] { images[name.lowercased()] ?? [] }

    public func note(withInode inode: UInt64) -> VaultPath? {
        notes.first { $0.inode == inode }?.path
    }

    public func contains(note path: VaultPath) -> Bool {
        children[path.parent]?.notes.contains(path) ?? false
    }
}

extension VaultRoot {
    private static let skippedFolders: Set<String> = ["node_modules"]

    /// Lists visible folders, Markdown files and images. Skips hidden entries, symbolic links, packages and vendor folders.
    public func list(isCancelled: () -> Bool = { false }) throws -> VaultListing {
        var notes: [VaultEntry] = []
        var folders: [VaultPath] = []
        var images: [VaultPath] = []
        let top = try openRoot()
        try walk(top, at: .root, notes: &notes, folders: &folders, images: &images, isCancelled: isCancelled)
        return VaultListing(notes: notes, folders: folders, images: images)
    }

    private func walk(
        _ folder: borrowing Descriptor,
        at path: VaultPath,
        notes: inout [VaultEntry],
        folders: inout [VaultPath],
        images: inout [VaultPath],
        isCancelled: () -> Bool
    ) throws {
        if isCancelled() { throw CancellationError() }
        // fdopendir takes ownership of its descriptor.
        let copy = openat(folder.raw, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard copy >= 0 else { throw VaultError.last }
        guard let stream = fdopendir(copy) else {
            close(copy)
            throw VaultError.last
        }
        defer { closedir(stream) }

        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            guard !name.hasPrefix("."), let child = path.appending(name) else { continue }

            var type = Int32(entry.pointee.d_type)
            if type == DT_UNKNOWN, let info = try? folder.entryStatus(name) {
                type = Int32(info.st_mode & S_IFMT) >> 12
            }
            if type == DT_REG, NoteName.isNote(name) {
                notes.append(VaultEntry(path: child, inode: entry.pointee.d_ino))
            } else if type == DT_REG, ImageName.isImage(name) {
                images.append(child)
            } else if type == DT_DIR, !Self.skippedFolders.contains(name), !isPackage(child, name: name) {
                guard let subfolder = try? folder.openFolder(name) else { continue }
                folders.append(child)
                try walk(subfolder, at: child, notes: &notes, folders: &folders, images: &images, isCancelled: isCancelled)
            }
        }
    }

    private func isPackage(_ path: VaultPath, name: String) -> Bool {
        guard name.contains(".") else { return false }
        return (try? url(for: path).resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
    }
}
