import AppKit
import MarginCore

/// Owns the open vault and its tabs, and keeps the interface in step with them.
@MainActor
final class WorkspaceController {
    let preferences: Preferences
    let recovery: RecoveryStore
    let commands = CommandRegistry()
    let hotKey: HotKeyService
    let access: VaultAccess
    let now: () -> Date
    private(set) var view: RootView!
    /// Set once by the app delegate, after both objects exist.
    weak var panelController: PanelController? {
        didSet { panelController?.panel.onEscape = { [weak self] in self?.handleEscape() } }
    }

    private(set) var vault: OpenVault?
    private(set) var notes: [OpenNote] = []
    private(set) var active: OpenNote?
    private(set) var recent: [VaultPath] = []
    private(set) var vaultError: VaultError?
    private let completionPopup = CompletionPopup()
    private var shownMessage: String?

    init(
        preferences: Preferences, recovery: RecoveryStore, hotKey: HotKeyService, now: @escaping () -> Date = { Date() }
    ) {
        self.preferences = preferences
        self.recovery = recovery
        self.hotKey = hotKey
        self.now = now
        access = VaultAccess(preferences: preferences)
        registerCommands()
        let contextMenu = NSMenu()
        view = RootView(commands: commands, contextMenu: contextMenu)
        for id in [CommandID.newNote, .newFolder, .copyPath, .copyWikiLink, .revealInFinder] {
            contextMenu.addItem(commands.menuItem(id))
        }
        connectInterface()
        applyPreferences()
        refresh()
    }

    private func connectInterface() {
        view.tabs.onSelect = { [weak self] path in self?.open(path) }
        view.tabs.onClose = { [weak self] path in
            guard let self, let note = note(at: path) else { return }
            Task { await self.close(note) }
        }
        view.explorer.onOpen = { [weak self] path in
            self?.view.closeDrawer()
            self?.open(path)
        }
        view.explorer.onEscape = { [weak self] in self?.handleEscape() }
        view.explorer.onExpansionChange = { [weak self] in self?.persist() }
        view.onLayoutChange = { [weak self] in
            self?.persist()
            self?.refresh()
        }
        view.overlays.fallbackResponder = { [weak self] in self?.focusTarget }
        commands.isBlocked = { [weak self] id in
            self?.view.overlays.hasForm == true && ![.quit, .hidePanel].contains(id)
        }
        commands.willRun = { [weak self] id in
            guard let self else { return }
            let isToggle = (view.overlays.top as? PickerLayer)?.opener == id
            if !isToggle { view.overlays.dismissLists() }
        }
        preferences.onChange = { [weak self] in self?.applyPreferences() }
    }

    private func applyPreferences() {
        let reducesTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        view.backgroundOpacity = reducesTransparency ? 1 : preferences.opacity
        for note in notes { note.editor?.restyle(fontSize: preferences.fontSize, isStyled: preferences.isStylingEnabled) }
        panelController?.applyAppearance()
    }

    var focusTarget: NSResponder? {
        if let form = view.overlays.top { return form.initialFocus }
        return active?.editor?.textView ?? view
    }

    // MARK: Vault

    /// Attaches the vault from the last session, if there is one.
    func restoreVault() async {
        do {
            guard let url = try access.restore() else { return }
            try await attach(VaultRoot(url: url))
        } catch {
            vaultError = error as? VaultError ?? .vaultUnavailable
            refresh()
        }
    }

    func chooseVault() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = true
        picker.prompt = "Use Folder"
        picker.message = "Choose your notes folder. Margin reads and writes Markdown files inside it and nowhere else."
        let finish = { [weak self] (response: NSApplication.ModalResponse) in
            guard response == .OK, let url = picker.url else { return }
            Task { await self?.switchVault(to: url) }
        }
        if let panel = panelController?.panel, panel.isVisible {
            picker.beginSheetModal(for: panel, completionHandler: finish)
        } else {
            picker.begin(completionHandler: finish)
        }
    }

    private func switchVault(to url: URL) async {
        // Edits belong to the vault they were typed in, so they must be safe before it goes away.
        guard await flushAll() else {
            showUnsavedProblem()
            return
        }
        do {
            let root = try VaultRoot(url: url)
            try access.adopt(url)
            try await attach(root)
        } catch {
            vaultError = error as? VaultError ?? .vaultUnavailable
            refresh()
        }
    }

    func attach(_ root: VaultRoot) async throws {
        detach()
        let vault = OpenVault(root: root)
        self.vault = vault
        vaultError = nil
        vault.onListingChange = { [weak self] in self?.listingChanged() }
        vault.onFilesChange = { [weak self] paths in self?.filesChanged(paths) }
        vault.images.onChange = { [weak self] path in self?.refreshImages(path) }

        let recovery = recovery
        _ = try? await recovery.run { $0.removeLeftovers(in: root) }

        let state = preferences.workspace(for: root.id)
        recent = state.recent
        view.isExplorerPinned = state.isExplorerPinned
        view.explorerWidth = CGFloat(state.explorerWidth).clamped(to: Metrics.explorerWidths)
        view.arrange()
        notes = state.tabs.map { tab in
            let note = makeNote(tab.path)
            note.caret = tab.caret
            note.firstVisibleCharacter = tab.firstVisibleCharacter
            return note
        }
        await vault.refresh()
        view.explorer.expand(state.expandedFolders)
        if let path = state.active ?? notes.first?.path, let note = note(at: path) { await activate(note) }
        refresh()
        await offerDrafts()
    }

    private func detach() {
        guard vault != nil else { return }
        persist()
        notes.forEach { $0.close() }
        notes = []
        active = nil
        vault?.detach()
        vault = nil
    }

    private func listingChanged() {
        guard let vault else { return }
        view.explorer.show(vault.listing, vaultName: vault.root.url.lastPathComponent)
        refresh()
        refreshImages()
    }

    private func refreshImages(_ image: VaultPath? = nil) {
        for note in notes { note.editor?.refreshImages(image) }
    }

    private func filesChanged(_ paths: Set<VaultPath>?) {
        vault?.images.filesChanged(paths)
        for note in notes where paths?.contains(note.path) ?? true {
            Task {
                await note.reconcile()
                await followIfMoved(note)
            }
        }
    }

    /// Compares every open note with the disk, for moments when change events may have been missed.
    func reconcileAll() {
        guard let vault else { return }
        Task {
            await vault.refresh()
            filesChanged(nil)
        }
    }

    /// Follows a note that disappeared from its path when the same file now has another name in this vault.
    private func followIfMoved(_ note: OpenNote) async {
        guard let vault, let session = note.session, session.state == .missing,
              let newPath = vault.listing.note(withInode: session.identity.inode), newPath != note.path,
              let found = try? await vault.root.run({ try $0.read(newPath) }),
              found.identity == session.identity else { return }
        note.follow(to: newPath)
        await session.reconcile()
        persist()
    }

    private func moved(_ note: OpenNote, to url: URL) {
        Task {
            await vault?.refresh()
            await note.reconcile()
            await followIfMoved(note)
        }
    }

    // MARK: Tabs

    func note(at path: VaultPath) -> OpenNote? { notes.first { $0.path == path } }

    private func makeNote(_ path: VaultPath) -> OpenNote {
        let note = OpenNote(path: path, root: vault!.root, recovery: recovery, preferences: preferences)
        note.onChange = { [weak self] _ in self?.refresh() }
        note.onMove = { [weak self] note, url in self?.moved(note, to: url) }
        return note
    }

    /// Shows a note in its tab, or in a new one.
    func open(_ path: VaultPath) {
        Task { await openAndWait(path) }
    }

    @discardableResult
    func openAndWait(_ path: VaultPath) async -> OpenNote? {
        guard vault != nil else { return nil }
        let note = note(at: path) ?? {
            let note = makeNote(path)
            let position = active.flatMap { current in notes.firstIndex { $0 === current } }.map { $0 + 1 } ?? notes.count
            notes.insert(note, at: position)
            return note
        }()
        await activate(note)
        return note
    }

    private func activate(_ note: OpenNote) async {
        if let active, active !== note {
            active.rememberPosition()
            active.editor?.cancelCompletion()
            if let session = active.session { Task { await session.save() } }
        }
        active = note
        recent.removeAll { $0 == note.path }
        recent.insert(note.path, at: 0)
        recent = Array(recent.prefix(PathSearch.resultLimit))
        await note.load()
        guard active === note else { return }
        refresh()
        // The panel may have lost focus while the note was loading. Changing its first responder doesn't take focus back.
        if view.overlays.top == nil, let editor = note.editor { view.window?.makeFirstResponder(editor.textView) }
        view.explorer.reveal(note.path)
        persist()
    }

    func selectNeighbor(_ step: Int) {
        guard let active, let index = notes.firstIndex(where: { $0 === active }), notes.count > 1 else { return }
        open(notes[(index + step + notes.count) % notes.count].path)
    }

    /// Closes a tab once its text is safe. Closing the last one hides the panel.
    func close(_ note: OpenNote) async {
        note.editor?.textView.unmarkText()
        if let session = note.session, await !session.save(), await !session.writeDraft() {
            await activate(note)
            showUnsavedProblem()
            return
        }
        guard let index = notes.firstIndex(where: { $0 === note }) else { return }
        note.rememberPosition()
        note.close()
        notes.remove(at: index)
        if active === note {
            active = nil
            if notes.isEmpty {
                refresh()
                panelController?.hide()
            } else {
                await activate(notes[min(index, notes.count - 1)])
            }
        }
        refresh()
        persist()
    }

    // MARK: Safety

    /// Saves everything. True when each note is on disk or in a completed draft.
    func flushAll() async -> Bool {
        var isSafe = true
        for note in notes {
            guard let session = note.session else { continue }
            note.editor?.textView.unmarkText()
            // The draft comes first: another app can hold up a coordinated save, but not a draft.
            await session.writeDraft()
            await session.saveWithin(.seconds(3))
            if !session.isRecoverable { isSafe = false }
        }
        return isSafe
    }

    func flushActive() {
        if let session = active?.session { Task { await session.save() } }
    }

    /// After hiding: brings the panel back, without taking focus, if some text is neither saved nor drafted.
    func flushAfterHiding() {
        persist()
        view.overlays.dismissLists()
        vault?.images.removePictures()
        Task {
            if await !flushAll() {
                panelController?.showWithoutFocus()
                showUnsavedProblem()
            }
        }
    }

    func showUnsavedProblem() {
        guard let note = notes.first(where: { $0.session?.isRecoverable == false }) else { return }
        Task { await activate(note) }
    }

    // MARK: Interface

    func handleEscape() {
        if view.overlays.top != nil {
            view.overlays.cancelTop()
        } else if view.isDrawerOpen {
            view.closeDrawer()
            panelController?.focusEditor()
        } else {
            panelController?.hide()
        }
    }

    func refresh() {
        view.tabs.show(notes.map { TabItem(path: $0.path, badge: badge(for: $0), isActive: $0 === active) })
        view.navigation.show(path: active?.path, isExplorerOpen: view.isExplorerVisible)
        let status = status
        view.status.show(status, recoveryTitle: status.recovery.map { commands[$0].title })
        showActiveContent()
    }

    private func badge(for note: OpenNote) -> TabItem.Badge {
        if case .unavailable = note.content { return .problem }
        return switch note.session?.state {
        case nil, .clean: .none
        case .dirty, .saving: .dirty
        case .conflict, .missing, .failed: .problem
        }
    }

    private func indexSummary(_ vault: OpenVault) -> String {
        guard vault.isIndexed else { return "Indexing…" }
        let count = vault.listing.notes.count
        return count == 1 ? "1 note" : "\(count.formatted()) notes"
    }

    var status: StatusBar.Status {
        guard let active else {
            return .init(text: vault.map(indexSummary) ?? "No vault")
        }
        switch active.content {
        case .notLoaded: return .init(text: "Opening…")
        case .readOnly(_, let reason): return .init(text: reason, tone: .warning, recovery: .openExternally)
        case .unavailable(let error):
            return .init(text: error.message, tone: .error, recovery: error == .tooLarge ? .openExternally : .retrySave)
        case .editable(_, let session):
            if session.draftError != nil, session.hasUnsavedEdits {
                return .init(text: "Can't store a recovery copy", tone: .error, recovery: .saveCopy)
            }
            return switch session.state {
            case .clean: .init(text: "Saved")
            case .dirty: .init(text: "Unsaved")
            case .saving: .init(text: "Saving…")
            case .conflict: .init(text: "Conflict", tone: .warning, recovery: .resolveConflict)
            case .missing: .init(text: "File missing", tone: .error, recovery: .locateNote)
            case .failed(let error): .init(text: error.message, tone: .error, recovery: .retrySave)
            }
        }
    }

    private func showActiveContent() {
        if let active, let editor = active.editor {
            connect(editor, to: active)
            shownMessage = nil
            view.showContent(editor.scrollView)
            return
        }
        // Rebuilding an unchanged message would take keyboard focus away from its buttons.
        let key = "\(active?.path.string ?? "-") \(status.text) \(vault == nil) \(vaultError?.code ?? "") \(hotKey.current?.label ?? "")"
        guard key != shownMessage else { return }
        shownMessage = key
        let message: MessageView
        if let active, case .unavailable(let error) = active.content {
            message = MessageView(symbol: "exclamationmark.triangle", title: active.path.title, message: error.message)
        } else if active != nil {
            return
        } else if vaultError != nil {
            message = MessageView(
                symbol: "externaldrive.badge.exclamationmark", title: "Vault unavailable",
                message: "Margin can't reach your notes folder. Unsaved edits are kept in Recovery.",
                buttons: [
                    TextButton("Reconnect", role: .primary) { [weak self] in self?.commands.run(.reconnectVault) },
                    TextButton("Choose Another Folder…") { [weak self] in self?.commands.run(.changeVault) },
                ]
            )
        } else if vault == nil {
            message = MessageView(
                symbol: "note.text", title: "Take notes beside anything",
                message: "Choose the folder that holds your Markdown notes, such as an Obsidian vault. "
                    + "Margin only works inside that folder.\n\n\(shortcutHint)",
                buttons: [TextButton("Choose Vault…", role: .primary) { [weak self] in self?.commands.run(.changeVault) }]
                    + shortcutButtons
            )
        } else {
            message = MessageView(
                symbol: "doc.text", title: "No note open", message: "Open a note or start a new one.\n\n\(shortcutHint)",
                buttons: [NSStackView.row([
                    TextButton("Open Note  ⌘O") { [weak self] in self?.commands.run(.quickSwitcher) },
                    TextButton("New Note  ⌘N") { [weak self] in self?.commands.run(.newNote) },
                ])] + shortcutButtons
            )
        }
        view.showContent(message)
    }

    private var shortcutHint: String {
        if let label = hotKey.current?.label { return "Press \(label) in any app to show or hide this panel." }
        guard hotKey.failure != nil else { return "The global shortcut is off. Use the menu bar icon to show this panel." }
        return "The shortcut \(preferences.hotKey?.label ?? "") doesn't work yet, because macOS or another app already uses it."
    }

    private var shortcutButtons: [NSView] {
        guard hotKey.failure != nil else { return [] }
        return [TextButton("Choose a Shortcut…") { [weak self] in self?.commands.run(.settings) }]
    }

    private func connect(_ editor: EditorController, to note: OpenNote) {
        guard editor.onEscape == nil, let vault else { return }
        editor.onPasteImages = { [weak self, weak note] images in
            guard let self, let note else { return }
            Task { await self.paste(images, into: note) }
        }
        editor.showImages(from: vault.images) { [weak vault, weak note] target in
            guard let vault, let note else { return nil }
            return ImageEmbed.resolve(target, from: note.path, in: vault.listing)
        }
        editor.indentation = { [weak vault] in vault?.indentation ?? Indentation() }
        editor.onEscape = { [weak self] in self?.handleEscape() }
        editor.onOpenLink = { [weak self] target in self?.followLink(target) }
        editor.onCompletionChange = { [weak self, weak editor] completion in
            guard let self, let editor else { return }
            showCompletion(completion, for: editor)
        }
        editor.onCompletionCommand = { [weak self] in self?.completionPopup.list.handle($0) ?? false }
    }

    private func showCompletion(_ completion: WikiLink.Completion?, for editor: EditorController) {
        guard let completion, let vault, let caret = editor.caretRect(in: view) else {
            completionPopup.removeFromSuperview()
            return
        }
        let matches = vault.search.matches(for: completion.query, recent: recent, limit: 20)
        guard !matches.isEmpty else {
            completionPopup.removeFromSuperview()
            return
        }
        let rows = matches.map { path in
            PickerRow(title: path.title, detail: path.parent.isRoot ? nil : path.parent.string) { [weak editor] in
                editor?.complete(with: WikiLink.target(for: path, in: vault.listing))
            }
        }
        completionPopup.show(rows, near: caret, in: view)
    }

    // MARK: State

    func persist() {
        guard let vault else { return }
        active?.rememberPosition()
        var state = WorkspaceState()
        state.tabs = notes.map {
            .init(path: $0.path, caret: $0.caret, firstVisibleCharacter: $0.firstVisibleCharacter)
        }
        state.active = active?.path
        state.recent = recent
        state.expandedFolders = view.explorer.expandedFolders
        state.isExplorerPinned = view.isExplorerPinned
        state.explorerWidth = view.explorerWidth
        preferences.setWorkspace(state, for: vault.root.id)
    }
}

extension DocumentSession {
    /// Saves, but gives up waiting after `limit`. The save itself continues in the background.
    func saveWithin(_ limit: Duration) async {
        let (finished, signal) = AsyncStream.makeStream(of: Void.self)
        let save = Task {
            await self.save()
            signal.finish()
        }
        let timeout = Task {
            try? await Task.sleep(for: limit)
            signal.finish()
        }
        for await _ in finished {}
        timeout.cancel()
        _ = save
    }
}
