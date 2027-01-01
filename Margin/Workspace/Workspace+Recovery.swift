import AppKit
import MarginCore

/// Conflicts, missing files, drafts, settings and quitting.
extension WorkspaceController {
    // MARK: Conflicts

    func showConflict() {
        guard let note = active, let session = note.session, case .conflict(let disk) = session.state, let editor = note.editor else { return }
        let local = ConflictSheet.Version(title: "Your version", date: now(), text: editor.text)
        let other = ConflictSheet.Version(
            title: "Disk version", date: disk.modified,
            text: NoteFormat.normalizingNewlines(String(decoding: disk.data, as: UTF8.self))
        )
        view.overlays.present(ConflictSheet(
            path: note.path, local: local, disk: other,
            keepBoth: { [weak self] in Task { await self?.keepBoth(note) } },
            compare: { [weak self] in self?.view.overlays.present(CompareSheet(local, other)) },
            saveElsewhere: { [weak self] in self?.saveCopy() },
            useDisk: { [weak self] in self?.confirmUsingDisk(session) }
        ))
    }

    private func confirmUsingDisk(_ session: DocumentSession) {
        view.overlays.present(FormSheet.question(
            "Use the disk version?", "Your version leaves the editor. A copy stays in Recovery.",
            confirm: "Use Disk Version", role: .destructive
        ) { [weak self] in
            self?.view.overlays.dismissAll()
            Task {
                do { try await session.useDiskVersion() } catch { self?.showProblem("Couldn't keep a copy of your version", error) }
            }
        })
    }

    private func keepBoth(_ note: OpenNote) async {
        guard let vault, let session = note.session, let contents = session.encodedText else { return }
        let stamp = now().formatted(.verbatim(
            "\(year: .padded(4))\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)
        ))
        do {
            let copy = try await writeSibling(of: note.path, suffix: " (local conflict \(stamp))", contents: contents, in: vault)
            await session.localVersionWasKeptElsewhere()
            view.overlays.dismissAll()
            await vault.refresh()
            await openAndWait(copy)
        } catch {
            showProblem("Couldn't keep both versions", error)
        }
    }

    /// Creates "Title suffix.md" next to a note, with a number when that name is taken.
    private func writeSibling(of path: VaultPath, suffix: String, contents: Data, in vault: OpenVault) async throws -> VaultPath {
        // Leave room for the suffix and a number within the file system's name limit.
        var title = path.title
        while title.utf8.count + suffix.utf8.count > 240 { title.removeLast() }
        for number in 0..<1_000 {
            let name = title + suffix + (number == 0 ? "" : " \(number)") + ".md"
            guard let candidate = path.parent.appending(name) else { break }
            do {
                try await vault.root.run { try $0.createCoordinated(candidate, contents: contents) }
                return candidate
            } catch VaultError.alreadyExists {}
        }
        throw VaultError.alreadyExists
    }

    // MARK: Copies and missing files

    func saveCopy() {
        guard let note = active, let editor = note.editor else { return }
        export(note.session?.encodedText ?? Data(editor.text.utf8), suggested: note.path)
    }

    func export(_ contents: Data, suggested: VaultPath) {
        let picker = NSSavePanel()
        picker.nameFieldStringValue = suggested.title + " copy.md"
        picker.message = "Choose where to save a copy."
        let finish = { [weak self] (response: NSApplication.ModalResponse) in
            guard response == .OK, let url = picker.url else { return }
            do { try contents.write(to: url, options: .atomic) } catch { self?.showProblem("Couldn't save the copy", error) }
        }
        if let panel = panelController?.panel, panel.isVisible {
            picker.beginSheetModal(for: panel, completionHandler: finish)
        } else {
            picker.begin(completionHandler: finish)
        }
    }

    func locateMissingNote() {
        guard let note = active, let session = note.session, let vault else { return }
        let paths = vault.listing.notes.map(\.path)
        view.overlays.present(PickerLayer(placeholder: "Where is “\(note.path.title)” now?", placement: .top) { [weak self] query, show in
            var rows = PathSearch(paths: paths).matches(for: query.isEmpty ? note.path.title : query).map { path in
                PickerRow(symbol: "doc.text", title: path.title, detail: path.parent.string) {
                    guard self?.note(at: path) == nil else {
                        self?.open(path)
                        return
                    }
                    note.follow(to: path)
                    // If the chosen file has other contents this ends in a conflict, never in an overwrite.
                    Task { await session.reconcile() }
                }
            }
            rows.append(PickerRow(symbol: "square.and.arrow.down", title: "Save Copy…") { self?.saveCopy() })
            show([PickerSection(title: nil, rows: rows)])
        })
    }

    // MARK: Recovery

    /// At launch: drops drafts the disk already holds and shows the rest.
    func offerDrafts() async {
        guard let vault else { return }
        let root = vault.root
        let openDrafts = Set(notes.compactMap { $0.session?.draftID })
        let unresolved = try? await recovery.run { store in
            store.allDrafts().filter { draft in
                guard draft.vault == root.id, !openDrafts.contains(draft.id) else { return false }
                guard let disk = try? root.read(draft.path), disk.data == draft.contents else { return true }
                try? store.deleteDraft(draft.id)
                return false
            }
        }
        if unresolved?.isEmpty == false { showRecovery() }
    }

    func showRecovery() {
        let openDrafts = Set(notes.compactMap { $0.session?.draftID })
        Task {
            guard let (drafts, versions) = try? await recovery.run({ ($0.allDrafts(), $0.allVersions()) }) else { return }
            view.overlays.present(RecoverySheet(
                drafts: drafts.filter { !openDrafts.contains($0.id) }, versions: versions, vaultID: vault?.root.id ?? "",
                actions: .init(
                    restore: { [weak self] draft in Task { await self?.restore(draft) } },
                    compare: { [weak self] draft in Task { await self?.compare(draft) } },
                    export: { [weak self] in self?.export($0, suggested: $1) },
                    discardDraft: { [weak self] draft in self?.confirmDiscard(draft.path) { try $0.deleteDraft(draft.id) } },
                    discardVersion: { [weak self] version in self?.confirmDiscard(version.path) { try $0.deleteVersion(version) } }
                )
            ))
        }
    }

    private func confirmDiscard(_ path: VaultPath, _ delete: @escaping @Sendable (RecoveryStore) throws -> Void) {
        view.overlays.present(FormSheet.question(
            "Discard this copy?", "The kept copy of “\(path.string)” will be deleted. This can't be undone.",
            confirm: "Discard", role: .destructive
        ) { [weak self] in
            Task {
                guard let self else { return }
                do {
                    try await self.recovery.run(delete)
                    self.view.overlays.dismissAll()
                    self.showRecovery()
                } catch { self.showProblem("Couldn't delete the copy", error) }
            }
        })
    }

    private func restore(_ draft: Draft) async {
        guard let vault else { return }
        do {
            try await vault.root.run { try $0.createFolders(to: draft.path.parent) }
            let copy = try await writeSibling(of: draft.path, suffix: " (recovered)", contents: draft.contents, in: vault)
            try await recovery.run { try $0.deleteDraft(draft.id) }
            await vault.refresh()
            view.overlays.dismissAll()
            await openAndWait(copy)
        } catch {
            showProblem("Couldn't restore the draft", error)
        }
    }

    private func compare(_ draft: Draft) async {
        guard let vault else { return }
        let disk = try? await vault.root.run { try $0.read(draft.path) }
        func text(_ data: Data?) -> String { NoteFormat.normalizingNewlines(String(decoding: data ?? Data(), as: UTF8.self)) }
        view.overlays.present(CompareSheet(
            .init(title: "Draft", date: draft.saved, text: text(draft.contents)),
            .init(title: "Disk version", date: disk?.modified ?? now(), text: text(disk?.data))
        ))
    }

    func confirmClearHistory() {
        view.overlays.present(FormSheet.question(
            "Clear history?", "Deletes earlier versions of saved notes. Unsaved drafts and versions from other apps stay.",
            confirm: "Clear History", role: .destructive
        ) { [weak self] in
            Task {
                do { try await self?.recovery.run { try $0.clearHistory() } } catch { self?.showProblem("Couldn't clear history", error) }
            }
        })
    }

    // MARK: Settings

    func showSettings(focusOpacity: Bool) {
        view.overlays.present(SettingsSheet(
            preferences: preferences, hotKey: hotKey, vault: vault, focusOpacity: focusOpacity,
            actions: .init(
                bindHotKey: { [weak self] in self?.bindHotKey($0) },
                suspendHotKey: { [weak self] isRecording in
                    guard let self else { return }
                    if isRecording { hotKey.unbind() } else if let saved = preferences.hotKey { try? hotKey.bind(saved) }
                },
                changeVault: { [weak self] in self?.chooseVault() },
                pickFolder: { [weak self] in self?.pickFolder(alternative: $0, $1) },
                clearHistory: { [weak self] in self?.confirmClearHistory() },
                showRecovery: { [weak self] in self?.showRecovery() }
            )
        ))
    }

    /// Returns a message when the system refuses the shortcut. The previous one then stays active.
    private func bindHotKey(_ new: HotKey?) -> String? {
        guard let new else {
            hotKey.unbind()
            preferences.hotKey = nil
            return nil
        }
        do throws(HotKeyService.Failure) {
            try hotKey.bind(new)
            preferences.hotKey = new
            return nil
        } catch {
            return error.message
        }
    }

    // MARK: Quitting

    /// True when it is safe to quit. Otherwise shows the note that needs a decision.
    func prepareToQuit() async -> Bool {
        persist()
        if await flushAll() { return true }
        guard let failing = notes.first(where: { $0.session?.isRecoverable == false }) else { return true }
        showUnsavedProblem()
        view.overlays.dismissAll()
        view.overlays.present(FormSheet.question(
            "“\(failing.path.title)” isn't saved",
            "Margin could neither save this note nor keep a recovery copy. Quitting now loses your latest edits.",
            confirm: "Discard Edits and Quit", role: .destructive
        ) { [weak self] in
            Task {
                for note in self?.notes ?? [] where note.session?.isRecoverable == false { await note.session?.discardEdits() }
                NSApp.terminate(nil)
            }
        })
        return false
    }
}
