import Foundation

public struct LoadedNote: Sendable {
    public let snapshot: FileSnapshot
    public let text: String
    public let format: NoteFormat

    public init(snapshot: FileSnapshot, text: String, format: NoteFormat) {
        self.snapshot = snapshot
        self.text = text
        self.format = format
    }
}

/// Disk access for one open note.
public protocol NoteStorage: Sendable {
    func read(_ path: VaultPath) async throws -> FileSnapshot
    func save(_ path: VaultPath, base: Data, candidate: Data) async throws -> SaveOutcome
}

/// Runs one note's transactions on a serial queue of its own. The methods contain no suspension point, so a
/// read-check-write sequence can't interleave with another one for the same note, and a file coordinator that
/// waits for another app blocks neither the main thread nor the shared concurrency pool.
public actor NoteWorker: NoteStorage {
    private let queue = DispatchSerialQueue(label: "local.margin.note", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let root: VaultRoot
    private let replacement: NoteReplacement
    private nonisolated(unsafe) weak var presenter: (any NSFilePresenter)?

    public init(root: VaultRoot, replacement: NoteReplacement, presenter: (any NSFilePresenter)? = nil) {
        self.root = root
        self.replacement = replacement
        self.presenter = presenter
    }

    public func read(_ path: VaultPath) throws -> FileSnapshot {
        try root.read(path)
    }

    public func save(_ path: VaultPath, base: Data, candidate: Data) throws -> SaveOutcome {
        try root.checkAvailable()
        guard try root.exists(path) else { return .missing }

        let coordinator = NSFileCoordinator(filePresenter: presenter)
        var coordinationError: NSError?
        var result: Result<SaveOutcome, any Error>?
        coordinator.coordinate(
            writingItemAt: root.url(for: path), options: .forReplacing, error: &coordinationError
        ) { url in
            result = Result {
                // A cooperating app may have moved the note while we waited for our turn.
                guard let current = root.path(for: url) else { throw VaultError.coordinationFailed }
                return try replacement.replace(current, base: base, with: candidate)
            }
        }
        guard let result else { throw VaultError.coordinationFailed }
        return try result.get()
    }
}

extension VaultRoot {
    /// Runs blocking vault work off the main thread.
    public func run<T: Sendable>(_ work: @escaping @Sendable (VaultRoot) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work(self) })
            }
        }
    }

    /// Creates a note under file coordination.
    public func createCoordinated(_ path: VaultPath, contents: Data) throws {
        var coordinationError: NSError?
        var result: Result<Void, any Error>?
        NSFileCoordinator().coordinate(
            writingItemAt: url(for: path), options: [], error: &coordinationError
        ) { _ in
            result = Result { try create(path, contents: contents) }
        }
        guard let result else { throw VaultError.coordinationFailed }
        try result.get()
    }
}
