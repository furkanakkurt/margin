import AppKit
import MarginCore
import os

/// Tells the system that Margin shows this file, so apps that use file coordination announce their changes.
private final class NotePresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    private let lock = NSLock()
    private var url: URL
    private let onChange: @Sendable () -> Void
    private let onMove: @Sendable (URL) -> Void
    let presentedItemOperationQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    init(url: URL, onChange: @escaping @Sendable () -> Void, onMove: @escaping @Sendable (URL) -> Void) {
        self.url = url
        self.onChange = onChange
        self.onMove = onMove
    }

    var presentedItemURL: URL? {
        get { lock.withLock { url } }
        set { if let newValue { lock.withLock { url = newValue } } }
    }

    func presentedItemDidChange() { onChange() }
    func presentedItemDidMove(to newURL: URL) { onMove(newURL) }

    func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        completionHandler(nil)
        onChange()
    }
}

/// A tab: the note's path, and once it has been shown, its editor and save session.
@MainActor
final class OpenNote {
    enum Content {
        case notLoaded
        case editable(EditorController, DocumentSession)
        /// Shown but never written, with the reason.
        case readOnly(EditorController, String)
        case unavailable(VaultError)
    }

    private(set) var path: VaultPath
    private(set) var content = Content.notLoaded
    var caret = 0
    var firstVisibleCharacter = 0
    var onChange: ((OpenNote) -> Void)?
    /// The coordinated location another app moved the file to. The workspace confirms it before following.
    var onMove: ((OpenNote, URL) -> Void)?

    private static let log = Logger(subsystem: "local.margin.editor", category: "save")
    private let root: VaultRoot
    private let recovery: RecoveryStore
    private let preferences: Preferences
    private var presenter: NotePresenter?
    private var loading: Task<Void, Never>?

    init(path: VaultPath, root: VaultRoot, recovery: RecoveryStore, preferences: Preferences) {
        self.path = path
        self.root = root
        self.recovery = recovery
        self.preferences = preferences
    }

    var session: DocumentSession? {
        if case .editable(_, let session) = content { session } else { nil }
    }

    var editor: EditorController? {
        switch content {
        case .editable(let editor, _), .readOnly(let editor, _): editor
        case .notLoaded, .unavailable: nil
        }
    }

    // MARK: Loading

    func load() async {
        switch content {
        case .editable, .readOnly: return
        case .notLoaded, .unavailable: break
        }
        if let loading {
            await loading.value
            return
        }
        let task = Task { await readFromDisk() }
        loading = task
        await task.value
        loading = nil
    }

    private func readFromDisk() async {
        let path = path
        do {
            let snapshot = try await root.run { try $0.read(path) }
            show(snapshot)
        } catch {
            content = .unavailable(error as? VaultError ?? .notFound)
        }
        onChange?(self)
    }

    private func show(_ snapshot: FileSnapshot) {
        do {
            let (text, format) = try NoteFormat.decode(snapshot.data)
            guard snapshot.isWritable else {
                content = .readOnly(makeEditor(text, isEditable: false), "Read-only: this file can't be changed here.")
                return
            }
            guard root.canReplaceSafely else {
                content = .readOnly(makeEditor(text, isEditable: false), "Read-only: this volume can't replace files safely.")
                return
            }
            startEditing(LoadedNote(snapshot: snapshot, text: text, format: format))
        } catch .mixedNewlines {
            let text = NoteFormat.normalizingNewlines(String(decoding: snapshot.data, as: UTF8.self))
            content = .readOnly(makeEditor(text, isEditable: false), NoteFormat.Unsupported.mixedNewlines.message)
        } catch {
            content = .readOnly(makeEditor("", isEditable: false), error.message)
        }
    }

    private func makeEditor(_ text: String, isEditable: Bool) -> EditorController {
        let editor = EditorController(
            title: path.title, text: text, isEditable: isEditable,
            fontSize: preferences.fontSize, isStyled: preferences.isStylingEnabled
        )
        editor.restore(caret: caret, firstVisibleCharacter: firstVisibleCharacter)
        return editor
    }

    private func startEditing(_ note: LoadedNote) {
        let editor = makeEditor(note.text, isEditable: true)
        let presenter = NotePresenter(
            url: root.url(for: path),
            onChange: { [weak self] in Task { @MainActor in await self?.reconcile() } },
            onMove: { [weak self] url in Task { @MainActor in if let self { self.onMove?(self, url) } } }
        )
        NSFileCoordinator.addFilePresenter(presenter)
        self.presenter = presenter

        let worker = NoteWorker(
            root: root, replacement: NoteReplacement(root: root, journal: recovery), presenter: presenter
        )
        let session = DocumentSession(
            path: path, note: note, root: root, storage: worker, recovery: recovery, scheduler: TaskScheduler()
        )
        session.editor = editor
        session.onStateChange = { [weak self] session in
            if case .failed(let error) = session.state { Self.log.error("save failed: \(error.code, privacy: .public)") }
            if let self { onChange?(self) }
        }
        editor.onEdit = { [weak session] in session?.noteEdited() }
        editor.onCompositionEnd = { [weak self] in Task { await self?.reconcile() } }
        content = .editable(editor, session)
    }

    // MARK: Changes

    func reconcile() async {
        switch content {
        case .editable(_, let session):
            await session.reconcile()
        case .readOnly, .unavailable:
            // Whatever made it unreadable may be gone now.
            rememberPosition()
            content = .notLoaded
            await load()
        case .notLoaded:
            break
        }
    }

    func follow(to newPath: VaultPath) {
        path = newPath
        editor?.setTitle(newPath.title)
        presenter?.presentedItemURL = root.url(for: newPath)
        session?.moved(to: newPath)
        onChange?(self)
    }

    func rememberPosition() {
        guard let editor else { return }
        caret = editor.caret
        firstVisibleCharacter = editor.firstVisibleCharacter
    }

    func close() {
        session?.close()
        if let presenter { NSFileCoordinator.removeFilePresenter(presenter) }
        presenter = nil
        content = .notLoaded
    }
}
