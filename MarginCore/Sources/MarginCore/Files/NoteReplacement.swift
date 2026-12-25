import Darwin
import Foundation

public enum TransactionStage: String, Sendable, CaseIterable {
    case beforeRead
    case afterCheck
    case partiallyStaged
    case staged
    case beforeSwap
    case afterSwap
    case verifying
}

/// What the transaction needs from the recovery store. Calls happen on the document's serial queue.
public protocol TransactionJournal: Sendable {
    /// Makes the version that is about to be replaced durable.
    func retainPrevious(_ data: Data, of path: VaultPath, vault: String) throws
    /// Keeps bytes from another writer that Margin displaced without having seen them.
    func retainUnexpected(_ data: Data, of path: VaultPath, vault: String) throws
    func begin(_ record: TransactionRecord) throws
    func finish(_ id: String)
}

public struct TransactionRecord: Codable, Sendable, Equatable {
    public let id: String
    public let vault: String
    public let folder: VaultPath
    public let note: VaultPath
    public let base: Digest
    public let candidate: Digest
}

public enum SaveOutcome: Sendable, Equatable {
    /// Disk holds the candidate. The identity is the file that now carries the note's name.
    case saved(FileIdentity)
    /// Disk holds bytes that are neither the base nor the candidate. They were not overwritten.
    case conflict(FileSnapshot)
    case missing
}

public struct NoteReplacement: Sendable {
    let root: VaultRoot
    let journal: any TransactionJournal
    let atStage: @Sendable (TransactionStage) throws -> Void

    public init(
        root: VaultRoot,
        journal: any TransactionJournal,
        atStage: @escaping @Sendable (TransactionStage) throws -> Void = { _ in }
    ) {
        self.root = root
        self.journal = journal
        self.atStage = atStage
    }

    /// Replaces a note only if it still holds `base`.
    ///
    /// The new bytes are staged next to the note and exchanged with it atomically, which hands back the file that
    /// was there at that instant. If another program wrote between the check and the exchange, its bytes are in
    /// that displaced file: they are retained and put back, and the caller gets a conflict.
    public func replace(_ path: VaultPath, base: Data, with candidate: Data) throws -> SaveOutcome {
        try atStage(.beforeRead)
        do {
            let folder = try root.openFolder(path.parent)
            let current = try VaultRoot.read(path.name, in: folder)
            return try replace(path, holding: current, base: base, with: candidate, in: folder)
        } catch VaultError.notFound {
            return .missing
        }
    }

    private func replace(
        _ path: VaultPath,
        holding current: FileSnapshot,
        base: Data,
        with candidate: Data,
        in folder: borrowing Descriptor
    ) throws -> SaveOutcome {
        if current.data == candidate { return .saved(current.identity) }
        guard current.data == base else { return .conflict(current) }

        let original = try folder.openFile(path.name)
        let info = try original.status()
        guard info.st_nlink == 1 else { throw VaultError.multipleLinks }
        guard faccessat(folder.raw, path.name, W_OK, 0) == 0 else { throw VaultError.last }
        try atStage(.afterCheck)

        try journal.retainPrevious(base, of: path, vault: root.id)
        let staging = StagedName()
        try journal.begin(TransactionRecord(
            id: staging.id,
            vault: root.id,
            folder: path.parent,
            note: path,
            base: Digest(of: base),
            candidate: Digest(of: candidate)
        ))

        do {
            try stage(candidate, as: staging, in: folder, like: original, info: info)
            try atStage(.beforeSwap)
            try folder.rename(staging.complete, to: path.name, flags: UInt32(RENAME_SWAP))
        } catch {
            try? folder.unlink(staging.partial)
            try? folder.unlink(staging.complete)
            journal.finish(staging.id)
            throw error
        }

        try atStage(.afterSwap)
        return try settle(path, base: base, candidate: candidate, staging: staging, in: folder)
    }

    private func stage(
        _ data: Data,
        as staging: StagedName,
        in folder: borrowing Descriptor,
        like original: borrowing Descriptor,
        info: stat
    ) throws {
        let file = try folder.createFile(staging.partial, mode: 0o600)
        let half = data.count / 2
        try file.writeAll(data.prefix(half))
        try atStage(.partiallyStaged)
        try file.writeAll(data.dropFirst(half))
        try copyMetadata(from: original, info: info, to: file)
        try file.flushToDisk()
        try folder.rename(staging.partial, to: staging.complete, flags: UInt32(RENAME_EXCL))
        try atStage(.staged)
    }

    private func copyMetadata(
        from original: borrowing Descriptor,
        info: stat,
        to file: borrowing Descriptor
    ) throws(VaultError) {
        guard fcopyfile(original.raw, file.raw, nil, copyfile_flags_t(COPYFILE_METADATA)) == 0 else { throw .last }

        var attributes = attrlist()
        attributes.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        attributes.commonattr = attrgroup_t(ATTR_CMN_CRTIME)
        var created = info.st_birthtimespec
        guard fsetattrlist(file.raw, &attributes, &created, MemoryLayout<timespec>.size, 0) == 0 else { throw .last }

        let now = timespec(tv_sec: 0, tv_nsec: Int(UTIME_NOW))
        guard futimens(file.raw, [now, now]) == 0 else { throw .last }
    }

    private func settle(
        _ path: VaultPath,
        base: Data,
        candidate: Data,
        staging: StagedName,
        in folder: borrowing Descriptor
    ) throws -> SaveOutcome {
        let displaced = try VaultRoot.read(staging.complete, in: folder)
        guard displaced.data == base else {
            return try restore(displaced, to: path, candidate: candidate, staging: staging, in: folder)
        }

        try folder.flushToDisk()
        try atStage(.verifying)
        defer { discard(staging, in: folder) }
        let written = try VaultRoot.read(path.name, in: folder)
        return written.data == candidate ? .saved(written.identity) : .conflict(written)
    }

    /// Another program wrote between the check and the swap: give its version the note's name back.
    private func restore(
        _ displaced: FileSnapshot,
        to path: VaultPath,
        candidate: Data,
        staging: StagedName,
        in folder: borrowing Descriptor
    ) throws -> SaveOutcome {
        try journal.retainUnexpected(displaced.data, of: path, vault: root.id)
        do throws(VaultError) {
            try folder.rename(staging.complete, to: path.name, flags: UInt32(RENAME_SWAP))
        } catch .notFound {
            // The other program also removed the name. The displaced version is retained above.
            journal.finish(staging.id)
            return .missing
        }
        let second = try VaultRoot.read(staging.complete, in: folder)
        if second.data != candidate {
            try journal.retainUnexpected(second.data, of: path, vault: root.id)
        }
        discard(staging, in: folder)
        return .conflict(try VaultRoot.read(path.name, in: folder))
    }

    private func discard(_ staging: StagedName, in folder: borrowing Descriptor) {
        try? folder.unlink(staging.complete)
        journal.finish(staging.id)
    }
}

extension VaultRoot {
    public enum LeftoverResult: Sendable, Equatable {
        case nothingLeft
        case removed
        /// The file held bytes that match neither side of the transaction, so they were handed back first.
        case unexpected(Data)
    }

    /// Cleans up after a transaction that a crash interrupted. Only touches the names in its record.
    public func removeLeftover(
        of record: TransactionRecord,
        retain: (Data) throws -> Void
    ) throws -> LeftoverResult {
        let folder = try openFolder(record.folder)
        let staging = StagedName(id: record.id)
        var result = LeftoverResult.nothingLeft
        if (try? folder.unlink(staging.partial)) != nil { result = .removed }

        let swapped: FileSnapshot
        do throws(VaultError) {
            swapped = try Self.read(staging.complete, in: folder)
        } catch .notFound {
            return result
        }
        let digest = Digest(of: swapped.data)
        if digest != record.base && digest != record.candidate {
            try retain(swapped.data)
            result = .unexpected(swapped.data)
        } else {
            result = .removed
        }
        try folder.unlink(staging.complete)
        return result
    }
}
