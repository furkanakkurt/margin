import Darwin
import Foundation

public struct Draft: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let vault: String
    public let vaultName: String
    public var path: VaultPath
    public let revision: Int
    public let saved: Date
    public let base: Digest
    /// The local version exactly as it would be written to the note.
    public let contents: Data

    public init(
        id: UUID, vault: String, vaultName: String, path: VaultPath,
        revision: Int, saved: Date, base: Digest, contents: Data
    ) {
        self.id = id
        self.vault = vault
        self.vaultName = vaultName
        self.path = path
        self.revision = revision
        self.saved = saved
        self.base = base
        self.contents = contents
    }
}

public struct RetainedVersion: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// A version Margin replaced on purpose. Subject to the history limits.
        case previous
        /// Another program's bytes that Margin displaced. Kept until the user deletes them.
        case unexpected
        /// Local text the user chose to drop.
        case discarded
    }

    public let id: UUID
    public let kind: Kind
    public let vault: String
    public let path: VaultPath
    public let saved: Date
    public let contents: Data
}

public struct RetentionLimits: Sendable {
    public var versionsPerNote = 10
    public var maximumAge: TimeInterval = 7 * 24 * 60 * 60
    public var totalBytes = 100 * 1024 * 1024

    public init() {}
}

/// Durable plaintext copies outside the vault: unsaved drafts, replaced versions and interrupted transactions.
///
/// Every method does blocking disk I/O. Call them from a document's queue or through `run`, never from the main thread.
public final class RecoveryStore: TransactionJournal, Sendable {
    private let folder: URL
    private let limits: RetentionLimits
    private let now: @Sendable () -> Date
    /// Guards the files against concurrent calls from several documents.
    private let queue = DispatchQueue(label: "local.margin.recovery", qos: .userInitiated)
    /// Keeps `run` calls in order, so an older draft can't overwrite a newer one.
    private let callers = DispatchQueue(label: "local.margin.recovery.callers", qos: .userInitiated)

    private var drafts: URL { folder.appending(path: "Drafts", directoryHint: .isDirectory) }
    private var versions: URL { folder.appending(path: "Versions", directoryHint: .isDirectory) }
    private var transactions: URL { folder.appending(path: "Transactions", directoryHint: .isDirectory) }

    public init(
        folder: URL,
        limits: RetentionLimits = RetentionLimits(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) throws {
        self.folder = folder
        self.limits = limits
        self.now = now
        for directory in [folder, drafts, versions, transactions] {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
        }
    }

    public func run<T: Sendable>(_ work: @escaping @Sendable (RecoveryStore) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            callers.async {
                continuation.resume(with: Result { try work(self) })
            }
        }
    }

    // MARK: Drafts

    public func save(_ draft: Draft) throws {
        try queue.sync { try write(draft, to: draftURL(draft.id)) }
    }

    /// Removes a draft once the disk holds its revision. A newer draft stays.
    public func retireDraft(_ id: UUID, through revision: Int) throws {
        try queue.sync {
            guard let draft: Draft = read(draftURL(id)), draft.revision <= revision else { return }
            try FileManager.default.removeItem(at: draftURL(id))
        }
    }

    public func allDrafts() -> [Draft] {
        queue.sync { contents(of: drafts).sorted { $0.saved > $1.saved } }
    }

    public func deleteDraft(_ id: UUID) throws {
        try queue.sync { try removeIfPresent(draftURL(id)) }
    }

    // MARK: Versions

    public func retainPrevious(_ data: Data, of path: VaultPath, vault: String) throws {
        try retain(data, of: path, vault: vault, kind: .previous)
    }

    public func retainUnexpected(_ data: Data, of path: VaultPath, vault: String) throws {
        try retain(data, of: path, vault: vault, kind: .unexpected)
    }

    public func retainDiscarded(_ data: Data, of path: VaultPath, vault: String) throws {
        try retain(data, of: path, vault: vault, kind: .discarded)
    }

    private func retain(_ data: Data, of path: VaultPath, vault: String, kind: RetainedVersion.Kind) throws {
        let version = RetainedVersion(
            id: UUID(), kind: kind, vault: vault, path: path, saved: now(), contents: data
        )
        try queue.sync {
            try write(version, to: versionURL(version))
            evictPreviousVersions()
        }
    }

    public func allVersions() -> [RetainedVersion] {
        queue.sync { contents(of: versions).sorted { $0.saved > $1.saved } }
    }

    public func deleteVersion(_ version: RetainedVersion) throws {
        try queue.sync { try removeIfPresent(versionURL(version)) }
    }

    /// Deletes replaced versions only. Drafts and other programs' versions stay.
    public func clearHistory() throws {
        try queue.sync {
            for file in listPrevious() { try removeIfPresent(file.url) }
        }
    }

    // MARK: Transactions

    public func begin(_ record: TransactionRecord) throws {
        try queue.sync { try write(record, to: transactions.appending(path: record.id)) }
    }

    public func finish(_ id: String) {
        queue.sync { try? removeIfPresent(transactions.appending(path: id)) }
    }

    /// Cleans up temporary files that an earlier crash left in this vault.
    public func removeLeftovers(in root: VaultRoot) {
        let records: [TransactionRecord] = queue.sync { contents(of: transactions) }
        for record in records where record.vault == root.id {
            let result = try? root.removeLeftover(of: record) { data in
                try retainUnexpected(data, of: record.note, vault: record.vault)
            }
            if result != nil { finish(record.id) }
        }
    }

    // MARK: Retention

    private struct PreviousFile {
        let url: URL
        let note: Substring
        let saved: Date
        let bytes: Int
    }

    /// The file name carries kind, note and date, so eviction never has to read the contents.
    private func versionURL(_ version: RetainedVersion) -> URL {
        let note = Digest(of: Data("\(version.vault)/\(version.path)".utf8)).hex.prefix(32)
        let milliseconds = Int(version.saved.timeIntervalSince1970 * 1_000)
        return versions.appending(path: "\(version.kind.rawValue)_\(note)_\(milliseconds)_\(version.id.uuidString)")
    }

    private func listPrevious() -> [PreviousFile] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: versions, includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        return files.compactMap { url in
            let parts = url.lastPathComponent.split(separator: "_")
            guard parts.count == 4, parts[0] == RetainedVersion.Kind.previous.rawValue,
                  let milliseconds = Double(parts[2]) else { return nil }
            let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return PreviousFile(
                url: url, note: parts[1], saved: Date(timeIntervalSince1970: milliseconds / 1_000), bytes: bytes
            )
        }
    }

    private func evictPreviousVersions() {
        let oldest = now().addingTimeInterval(-limits.maximumAge)
        var perNote: [Substring: Int] = [:]
        var total = 0
        for file in listPrevious().sorted(by: { $0.saved > $1.saved }) {
            perNote[file.note, default: 0] += 1
            total += file.bytes
            let isOverLimit = perNote[file.note]! > limits.versionsPerNote || total > limits.totalBytes
            if isOverLimit || file.saved < oldest {
                try? removeIfPresent(file.url)
            }
        }
    }

    // MARK: Files

    private func draftURL(_ id: UUID) -> URL { drafts.appending(path: id.uuidString) }

    private func read<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListDecoder().decode(T.self, from: data)
    }

    private func contents<T: Decodable>(of directory: URL) -> [T] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { !$0.lastPathComponent.hasPrefix(".") }.compactMap { read($0) }
    }

    private func write(_ value: some Encodable, to url: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(value)
        let directory = try Descriptor(raw: open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC))
        let temporary = "." + UUID().uuidString
        do {
            let file = try directory.createFile(temporary, mode: 0o600)
            try file.writeAll(data)
            // fsync survives a killed process. A full drive flush on every draft would cost milliseconds per keystroke burst.
            guard fsync(file.raw) == 0 else { throw VaultError.last }
            try directory.rename(temporary, to: url.lastPathComponent, flags: 0)
        } catch {
            try? directory.unlink(temporary)
            throw error
        }
    }

    private func removeIfPresent(_ url: URL) throws {
        guard unlink(url.path) == 0 || errno == ENOENT else { throw VaultError.last }
    }
}
