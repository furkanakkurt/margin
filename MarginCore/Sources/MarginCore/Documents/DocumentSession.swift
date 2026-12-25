import Foundation

/// The editor side of a document.
@MainActor
public protocol DocumentEditor: AnyObject {
    var text: String { get }
    /// True while an input method is composing. Its provisional text must not be saved or replaced.
    var isComposing: Bool { get }
    func replaceText(_ text: String)
}

/// Tracks one open note from the first keystroke to confirmed bytes on disk.
///
/// `revision` counts committed edits and `savedRevision` is the newest one the disk is known to hold. Whether the
/// note changed elsewhere is always decided by comparing bytes with `base`, never by timestamps.
@MainActor
public final class DocumentSession {
    public enum State: Equatable {
        case clean
        case dirty
        case saving
        /// Disk holds another program's version. Autosave is frozen until the user decides.
        case conflict(FileSnapshot)
        case missing
        case failed(VaultError)
    }

    public struct Timing: Sendable {
        public var draftDelay: Duration = .milliseconds(250)
        public var saveDelay: Duration = .milliseconds(500)
        public var longestUnsaved: Duration = .seconds(3)

        public init() {}
    }

    public let draftID = UUID()
    public let vaultID: String
    public private(set) var path: VaultPath
    public private(set) var format: NoteFormat
    public private(set) var identity: FileIdentity
    public private(set) var state: State = .clean {
        didSet { if state != oldValue { onStateChange?(self) } }
    }
    public private(set) var revision = 0
    public private(set) var savedRevision = 0
    public private(set) var draftRevision = 0
    public private(set) var draftError: VaultError?

    public weak var editor: (any DocumentEditor)?
    public var onStateChange: ((DocumentSession) -> Void)?

    private var base: Data
    private let vaultName: String
    private let storage: any NoteStorage
    private let recovery: RecoveryStore
    private let scheduler: any Scheduler
    private let timing: Timing

    private var saveTask: Task<Void, Never>?
    private var cancelDraft: (() -> Void)?
    private var cancelSave: (() -> Void)?
    private var cancelDeadline: (() -> Void)?

    public init(
        path: VaultPath, note: LoadedNote, root: VaultRoot, storage: any NoteStorage,
        recovery: RecoveryStore, scheduler: any Scheduler, timing: Timing = Timing()
    ) {
        self.path = path
        self.vaultID = root.id
        self.vaultName = root.url.lastPathComponent
        self.format = note.format
        self.identity = note.snapshot.identity
        self.base = note.snapshot.data
        self.storage = storage
        self.recovery = recovery
        self.scheduler = scheduler
        self.timing = timing
    }

    public var hasUnsavedEdits: Bool { revision != savedRevision }
    /// True when closing loses nothing: the disk or a completed draft holds the newest text.
    public var isRecoverable: Bool { !hasUnsavedEdits || draftRevision == revision }

    private var isFrozen: Bool {
        switch state {
        case .conflict, .missing: true
        default: false
        }
    }

    // MARK: Editing

    /// Call after every committed change to the text.
    public func noteEdited() {
        revision += 1
        if state == .clean || isFailed { state = .dirty }
        scheduleDraft()
        scheduleSave()
    }

    private var isFailed: Bool {
        if case .failed = state { true } else { false }
    }

    private func scheduleDraft() {
        guard cancelDraft == nil else { return }
        cancelDraft = scheduler.after(timing.draftDelay) { [weak self] in
            self?.cancelDraft = nil
            Task { await self?.writeDraft() }
        }
    }

    private func scheduleSave() {
        guard !isFrozen else { return }
        cancelSave?()
        cancelSave = scheduler.after(timing.saveDelay) { [weak self] in self?.autosave() }
        if cancelDeadline == nil {
            cancelDeadline = scheduler.after(timing.longestUnsaved) { [weak self] in self?.autosave() }
        }
    }

    private func cancelTimers() {
        cancelSave?()
        cancelDeadline?()
        cancelSave = nil
        cancelDeadline = nil
    }

    private func autosave() {
        cancelTimers()
        if editor?.isComposing == true || saveTask != nil {
            scheduleSave()
            return
        }
        Task { await saveOnceSerialized() }
    }

    // MARK: Drafts

    @discardableResult
    public func writeDraft() async -> Bool {
        guard let editor, !editor.isComposing, hasUnsavedEdits, draftRevision != revision else {
            return isRecoverable
        }
        let draft = Draft(
            id: draftID, vault: vaultID, vaultName: vaultName, path: path, revision: revision,
            saved: Date(), base: Digest(of: base), contents: format.encode(editor.text)
        )
        do {
            try await recovery.run { try $0.save(draft) }
            draftRevision = max(draftRevision, draft.revision)
            draftError = nil
        } catch {
            draftError = error as? VaultError ?? .system(EIO)
            onStateChange?(self)
        }
        return isRecoverable
    }

    private func retireDraft(through revision: Int) async {
        let id = draftID
        try? await recovery.run { try $0.retireDraft(id, through: revision) }
    }

    // MARK: Saving

    /// Saves until the disk holds the newest revision. Returns false when something needs the user's attention.
    @discardableResult
    public func save() async -> Bool {
        while hasUnsavedEdits, !isFrozen {
            await saveOnceSerialized()
            if isFailed || editor?.isComposing == true { break }
        }
        return !hasUnsavedEdits && !isFrozen
    }

    /// Starts a save, or waits for the one in flight. Two writes of the same note never overlap.
    private func saveOnceSerialized() async {
        if let saveTask {
            await saveTask.value
            return
        }
        let task = Task {
            await saveOnce()
            saveTask = nil
        }
        saveTask = task
        await task.value
    }

    private func saveOnce() async {
        guard let editor, !editor.isComposing else { return }
        cancelTimers()
        let savingRevision = revision
        let candidate = format.encode(editor.text)
        let expected = base
        state = .saving

        let outcome: SaveOutcome
        do {
            outcome = try await storage.save(path, base: expected, candidate: candidate)
        } catch {
            state = .failed(error as? VaultError ?? .system(EIO))
            await writeDraft()
            return
        }
        switch outcome {
        case .saved(let identity):
            base = candidate
            self.identity = identity
            savedRevision = savingRevision
            state = hasUnsavedEdits ? .dirty : .clean
            await retireDraft(through: savingRevision)
        case .conflict(let disk):
            await enterConflict(with: disk)
        case .missing:
            state = .missing
            await writeDraft()
        }
    }

    private func enterConflict(with disk: FileSnapshot) async {
        cancelTimers()
        state = .conflict(disk)
        let (base, path, vault) = (base, path, vaultID)
        try? await recovery.run { try $0.retainPrevious(base, of: path, vault: vault) }
        await writeDraft()
    }

    // MARK: External changes

    /// Compares the disk with what this session last confirmed and reacts to a difference.
    public func reconcile() async {
        if let saveTask { await saveTask.value }
        let expected = base
        let result: Result<FileSnapshot, any Error>
        do {
            result = .success(try await storage.read(path))
        } catch {
            result = .failure(error)
        }
        // A save finished while the read was under way, so the read may describe the time before it.
        guard expected == base, saveTask == nil else {
            await reconcile()
            return
        }
        switch result {
        case .success(let disk): await apply(disk)
        case .failure(let error): await applyReadFailure(error as? VaultError ?? .system(EIO))
        }
    }

    private func apply(_ disk: FileSnapshot) async {
        if disk.data == base {
            identity = disk.identity
            if state == .missing || isFailed { resume() }
            return
        }
        guard let editor, !editor.isComposing else { return }
        if hasUnsavedEdits {
            if disk.data == format.encode(editor.text) {
                await adopt(disk, reloading: false)
            } else if state != .conflict(disk) {
                await enterConflict(with: disk)
            }
            return
        }
        await adopt(disk, reloading: true)
    }

    private func applyReadFailure(_ error: VaultError) async {
        if error == .notFound {
            guard state != .missing else { return }
            cancelTimers()
            state = .missing
        } else {
            state = .failed(error)
        }
        await writeDraft()
    }

    private func resume() {
        state = hasUnsavedEdits ? .dirty : .clean
        if hasUnsavedEdits { scheduleSave() }
    }

    private func adopt(_ disk: FileSnapshot, reloading: Bool) async {
        do {
            let (text, format) = try NoteFormat.decode(disk.data)
            self.format = format
            base = disk.data
            identity = disk.identity
            if reloading { editor?.replaceText(text) }
            savedRevision = revision
            cancelTimers()
            state = .clean
            await retireDraft(through: revision)
        } catch {
            // The other program left something Margin can't represent. Keep the text on screen and don't write.
            await enterConflict(with: disk)
        }
    }

    // MARK: Resolving

    /// Follows a rename or move that the caller confirmed by file identity.
    public func moved(to newPath: VaultPath) {
        path = newPath
        if state == .missing { resume() }
        onStateChange?(self)
    }

    /// Shows the disk version after making the local text durable.
    public func useDiskVersion() async throws {
        guard case .conflict(let disk) = state, let editor else { return }
        let local = format.encode(editor.text)
        let (path, vault) = (path, vaultID)
        try await recovery.run { try $0.retainDiscarded(local, of: path, vault: vault) }
        await adopt(disk, reloading: true)
    }

    /// Shows the disk version after the local text was written to another note.
    public func localVersionWasKeptElsewhere() async {
        guard case .conflict(let disk) = state else { return }
        await adopt(disk, reloading: true)
    }

    public var encodedText: Data? { editor.map { format.encode($0.text) } }

    /// Drops unsaved edits. Only call after the user confirmed it.
    public func discardEdits() async {
        cancelTimers()
        cancelDraft?()
        cancelDraft = nil
        savedRevision = revision
        await retireDraft(through: revision)
    }

    public func close() {
        cancelTimers()
        cancelDraft?()
        cancelDraft = nil
    }
}
