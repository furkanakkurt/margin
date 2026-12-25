import Foundation
import Testing
@testable import MarginCore

/// A vault and a recovery folder in a temporary directory that is removed with this object.
final class Sandbox {
    let folder: URL
    let vaultURL: URL
    let root: VaultRoot
    let store: RecoveryStore

    init(limits: RetentionLimits = RetentionLimits(), now: @escaping @Sendable () -> Date = { Date() }) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "margin-tests-" + UUID().uuidString)
        vaultURL = folder.appending(path: "Vault", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        root = try VaultRoot(url: vaultURL)
        store = try RecoveryStore(folder: folder.appending(path: "Recovery"), limits: limits, now: now)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func write(_ text: String, to path: String) throws { try write(Data(text.utf8), to: path) }

    func write(_ data: Data, to path: String) throws {
        let url = vaultURL.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    func bytes(_ path: String) throws -> Data { try Data(contentsOf: vaultURL.appending(path: path)) }
    func text(_ path: String) throws -> String { String(decoding: try bytes(path), as: UTF8.self) }

    /// Every entry in the vault, hidden ones included.
    func allEntries() throws -> Set<String> {
        Set(try FileManager.default.subpathsOfDirectory(atPath: vaultURL.path))
    }

    func replacement(_ hook: @escaping @Sendable (TransactionStage) throws -> Void = { _ in }) -> NoteReplacement {
        NoteReplacement(root: root, journal: store, atStage: hook)
    }
}

func path(_ string: String) -> VaultPath { VaultPath(string)! }

extension Data {
    init(text: String) { self.init(text.utf8) }
}

@MainActor
final class ManualScheduler: Scheduler {
    private var now: Duration = .zero
    private var pending: [Int: (due: Duration, action: @MainActor () -> Void)] = [:]
    private var nextID = 0

    func after(_ delay: Duration, _ action: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let id = nextID
        nextID += 1
        pending[id] = (now + delay, action)
        return { [weak self] in self?.pending[id] = nil }
    }

    func advance(by duration: Duration) {
        let end = now + duration
        while let next = pending.filter({ $0.value.due <= end }).min(by: { $0.value.due < $1.value.due }) {
            now = next.value.due
            pending[next.key] = nil
            next.value.action()
        }
        now = end
    }
}

@MainActor
final class FakeEditor: DocumentEditor {
    var text: String
    var isComposing = false
    private(set) var reloads = 0

    init(_ text: String) { self.text = text }

    func replaceText(_ text: String) {
        self.text = text
        reloads += 1
    }
}

/// Waits for background work to reach a state, up to five seconds.
@MainActor
func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<1_000 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("condition was not met in time", sourceLocation: sourceLocation)
}
