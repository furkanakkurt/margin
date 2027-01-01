import AppKit
import MarginCore

/// Creating notes, daily notes, links and captures.
extension WorkspaceController {
    // MARK: New notes

    /// The folder selected in the visible explorer, then the active note's folder, then the default.
    private var targetFolder: VaultPath {
        if view.isExplorerVisible, let folder = view.explorer.selectedFolder { return folder }
        return active?.path.parent ?? preferences.newNoteFolder
    }

    func showNewNote(title: String = "Untitled", folder: VaultPath? = nil) {
        guard let vault else { return }
        // "Folder/Name" typed in the switcher names an existing folder.
        var folder = folder ?? targetFolder
        var title = title
        if let slash = title.lastIndex(of: "/"), let typed = VaultPath(String(title[..<slash])), vault.listing.folders.contains(typed) {
            folder = typed
            title = String(title[title.index(after: slash)...])
        }
        let templates = vault.listing.notes.map(\.path).filter { $0.string.localizedCaseInsensitiveContains("template") }
        let sheet = NewNoteSheet(
            title: title, folder: folder, root: vault.root, templates: templates,
            template: preferences.noteTemplate.flatMap { templates.contains($0) ? $0 : nil }
        )
        sheet.onPickFolder = { [weak self] in self?.pickFolder($0) }
        sheet.onOpenExisting = { [weak self] in self?.open($0) }
        sheet.onCreate = { [weak self, weak sheet] request in
            Task {
                guard let self, let sheet else { return }
                do {
                    try await self.create(request.path, template: request.template)
                    sheet.dismiss()
                    await self.openAndWait(request.path)
                    self.panelController?.focusEditor()
                } catch VaultError.alreadyExists {
                    sheet.validate()
                } catch {
                    sheet.showError(error.localizedDescription)
                }
            }
        }
        view.overlays.present(sheet)
    }

    private func create(_ path: VaultPath, template: VaultPath?, body: String? = nil) async throws {
        guard let vault else { throw VaultError.vaultUnavailable }
        var text = body ?? ""
        if let template {
            let source = try await vault.root.run { try $0.read(template) }
            guard let decoded = try? NoteFormat.decode(source.data) else { throw VaultError.notRegularFile }
            text = NoteTemplate.expand(decoded.text, title: path.title, date: now())
        }
        let contents = NoteFormat.newFile.encode(text)
        try await vault.root.run { try $0.createCoordinated(path, contents: contents) }
        await vault.refresh()
    }

    func showNewFolder() {
        guard let vault else { return }
        view.overlays.present(NewFolderSheet(parent: targetFolder, root: vault.root) { [weak self] path in
            try vault.root.createFolder(path)
            Task {
                await vault.refresh()
                self?.view.explorer.reveal(path)
            }
        })
    }

    /// `alternative` is a first row for a choice that isn't a folder.
    func pickFolder(alternative: PickerRow? = nil, _ completion: @escaping (VaultPath) -> Void) {
        guard let vault else { return }
        let folders = [VaultPath.root] + vault.listing.folders
        view.overlays.present(PickerLayer(placeholder: "Find a folder", placement: .top) { query, show in
            let needle = String(decoding: PathSearch.fold(query.trimmingCharacters(in: .whitespaces)), as: UTF8.self)
            func matches(_ text: String) -> Bool {
                needle.isEmpty || String(decoding: PathSearch.fold(text), as: UTF8.self).contains(needle)
            }
            let first = [alternative].compactMap { $0 }.filter { matches($0.title) }
            let rows = folders
                .filter { matches($0.string) }
                .prefix(200)
                .map { folder in
                    PickerRow(symbol: "folder", title: folder.isRoot ? vault.root.url.lastPathComponent : folder.string) { completion(folder) }
                }
            show([PickerSection(title: nil, rows: first + rows)])
        })
    }

    // MARK: Daily note

    func openDailyNote() {
        Task {
            await prepareDailyNote { [weak self] path in self?.open(path) }
        }
    }

    /// Finds or creates today's note. Asks first when folders are missing.
    private func prepareDailyNote(then use: @escaping (VaultPath) -> Void) async {
        guard let vault, let path = DailyNote.path(for: now(), in: preferences.dailyFolder, format: preferences.dailyFormat) else { return }
        let root = vault.root
        if (try? await root.run({ try $0.exists(path) })) == true {
            use(path)
            return
        }
        let hasFolder = (try? await root.run { try $0.exists(path.parent) }) ?? false
        let createNote = { [weak self] in
            Task {
                guard let self else { return }
                do {
                    try await root.run { try $0.createFolders(to: path.parent) }
                    try await self.create(path, template: self.preferences.dailyTemplate)
                    use(path)
                } catch VaultError.alreadyExists {
                    // Another device or app created today's note first. Its version wins.
                    await vault.refresh()
                    use(path)
                } catch {
                    self.showProblem("Couldn't create today's note", error)
                }
            }
        }
        if hasFolder {
            _ = createNote()
        } else {
            view.overlays.present(FormSheet.question(
                "Create today's note?", "This creates “\(path.string)” and the folders that are missing.", confirm: "Create"
            ) { _ = createNote() })
        }
    }

    func showProblem(_ title: String, _ error: any Error) {
        showProblem(title, message: error.localizedDescription)
    }

    private func showProblem(_ title: String, message: String) {
        let sheet = FormSheet(title: title, width: 340)
        sheet.add(NSTextField.paragraph(message, color: Palette.text))
        sheet.addButton("OK", role: .primary) { [weak sheet] in sheet?.dismiss() }
        view.overlays.present(sheet)
    }

    // MARK: Links

    func followLink(_ target: String) {
        guard let vault else { return }
        if ImageName.isImage(target) {
            let image = active.flatMap { ImageEmbed.resolve(target, from: $0.path, in: vault.listing) }
            if let image { NSWorkspace.shared.open(vault.root.url(for: image)) }
            return
        }
        switch WikiLink.resolve(target, in: vault.listing) {
        case .note(let path):
            open(path)
        case .ambiguous(let paths):
            view.overlays.present(PickerLayer(placeholder: "Several notes match “\(target)”", placement: .top) { [weak self] query, show in
                let rows = PathSearch(paths: paths).matches(for: query).map { path in
                    PickerRow(symbol: "doc.text", title: path.title, detail: path.parent.string) { self?.open(path) }
                }
                show([PickerSection(title: nil, rows: rows)])
            })
        case .missing:
            let path = VaultPath(target)
            let folder = path.map(\.parent).flatMap { vault.listing.folders.contains($0) ? $0 : nil }
            showNewNote(title: path?.name ?? target, folder: folder ?? preferences.newNoteFolder)
        }
    }

    // MARK: Clipboard

    /// Saves pasted images in the folder from Settings or where Obsidian would put them, then links them at the cursor.
    func paste(_ images: [PastedImage], into note: OpenNote) async {
        guard let vault else { return }
        let path = note.path
        let date = now()
        let folder = preferences.imageFolder
        do {
            let (rules, saved) = try await vault.root.run { root in
                var rules = root.attachmentRules()
                if let folder { rules = rules.saving(in: folder) }
                let saved = try images.map { image in
                    if case .file(let url) = image, let existing = root.path(for: url) { return existing }
                    let (name, data) = try image.contents(pastedAt: date)
                    return try root.addImage(data, named: name, for: path, rules: rules)
                }
                return (rules, saved)
            }
            note.editor?.insertAtCursor(saved.map { rules.embed($0, in: path, listing: vault.listing) }.joined(separator: "\n"))
            await vault.refresh()
        } catch {
            showProblem("Can't paste the image", error)
        }
    }

    func pasteAsQuote() {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .newlines), !text.isEmpty else {
            showProblem("Nothing to quote", message: "Copy some text first.")
            return
        }
        active?.editor?.insertBlock(MarkdownEditing.quote(NoteFormat.normalizingNewlines(text)))
    }

    func insertSource() {
        let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        do {
            let link = try Capture.sourceLink(title: "", url: text)
            active?.editor?.insertAtCursor(link)
        } catch {
            showProblem("The clipboard doesn't hold a link", error)
        }
    }

    func importCapture() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        do {
            showCapture(try Capture.parse(text))
        } catch {
            showProblem("Can't import this", error)
        }
    }

    func showCapture(_ capture: Capture) {
        let target = active.flatMap { $0.session != nil && $0.editor?.textView.isEditable == true ? $0 : nil }
        let sheet = CaptureSheet(capture, currentNote: target?.path.title, conceptsFolder: preferences.conceptsFolder)
        sheet.onInsert = { [weak self, weak sheet] destination, markdown, conceptTitle in
            guard let self, let sheet else { return }
            switch destination {
            case .cursor:
                sheet.dismiss()
                target?.editor?.insertBlock(markdown)
            case .today:
                Task {
                    await self.prepareDailyNote { path in
                        Task { await self.append(markdown, to: path, from: sheet) }
                    }
                }
            case .concept:
                Task { await self.createConcept(titled: conceptTitle, markdown: markdown, from: sheet) }
            }
        }
        view.overlays.present(sheet)
    }

    /// Appends through the note's own editor, so unsaved edits there are kept and the change is one undo step.
    private func append(_ markdown: String, to path: VaultPath, from sheet: CaptureSheet) async {
        guard let note = await openAndWait(path), note.session != nil, let editor = note.editor else {
            sheet.fail("Today's note can't be edited: \(status.text)")
            return
        }
        sheet.dismiss()
        editor.append(markdown)
        panelController?.focusEditor()
        await note.session?.save()
    }

    private func createConcept(titled title: String, markdown: String, from sheet: CaptureSheet) async {
        guard let vault else { return }
        let folder = preferences.conceptsFolder
        do {
            guard let path = folder.appending(try NoteName.fileName(forTitle: title)) else { return }
            try await vault.root.run { try $0.createFolders(to: folder) }
            try await create(path, template: nil, body: markdown + "\n")
            sheet.dismiss()
            await openAndWait(path)
            panelController?.focusEditor()
        } catch VaultError.alreadyExists {
            sheet.fail("A note with this title already exists in \(folder.isRoot ? "the vault" : folder.string).")
        } catch {
            sheet.fail(error.localizedDescription)
        }
    }
}
