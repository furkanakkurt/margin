import AppKit
import MarginCore

extension WorkspaceController {
    typealias Availability = Command.Availability

    func registerCommands() {
        registerNoteCommands()
        registerNavigationCommands()
        registerInsertCommands()
        registerViewAndSettingsCommands()
    }

    // MARK: Availability

    private func needsVault() -> Availability { vault == nil ? .disabled(reason: "Choose a vault first") : .enabled }
    private func needsWritableVault() -> Availability {
        guard let vault else { return needsVault() }
        return vault.root.canReplaceSafely ? .enabled : .disabled(reason: "This volume can't replace files safely")
    }

    private func needsNote() -> Availability { active == nil ? .disabled(reason: "Open a note first") : .enabled }

    private func needsEditableNote() -> Availability {
        guard active != nil else { return .disabled(reason: "Open a note first") }
        return active?.editor?.textView.isEditable == true ? .enabled : .disabled(reason: "This note is read-only")
    }

    private func only(when condition: Bool) -> Availability { condition ? .enabled : .hidden }

    private var isInConflict: Bool {
        if case .conflict = active?.session?.state { true } else { false }
    }

    private var hasFailed: Bool {
        if case .unavailable = active?.content { return true }
        if case .failed = active?.session?.state { return true }
        return false
    }

    // MARK: Commands

    private func registerNoteCommands() {
        commands.add(
            .resolveConflict, "Resolve Conflict", aliases: ["merge", "versions"], symbol: "arrow.triangle.branch", group: .note,
            isRelevant: { true }, availability: { [unowned self] in only(when: isInConflict) }
        ) { [unowned self] in showConflict() }
        commands.add(
            .locateNote, "Locate Missing Note", aliases: ["find file"], symbol: "questionmark.folder", group: .note,
            isRelevant: { true }, availability: { [unowned self] in only(when: active?.session?.state == .missing) }
        ) { [unowned self] in locateMissingNote() }
        commands.add(
            .retrySave, "Retry", aliases: ["retry save", "try again"], symbol: "arrow.clockwise", group: .note,
            isRelevant: { true }, availability: { [unowned self] in only(when: hasFailed) }
        ) { [unowned self] in retry() }
        commands.add(
            .newNote, "New Note", aliases: ["create file", "add"], symbol: "square.and.pencil", group: .note,
            shortcuts: [.init("n")], availability: { [unowned self] in needsWritableVault() }
        ) { [unowned self] in showNewNote() }
        commands.add(
            .newFolder, "New Folder", aliases: ["create directory"], symbol: "folder.badge.plus", group: .note,
            shortcuts: [.init("n", [.command, .shift])], availability: { [unowned self] in needsWritableVault() }
        ) { [unowned self] in showNewFolder() }
        commands.add(
            .save, "Save", aliases: ["flush", "write"], symbol: "square.and.arrow.down", group: .note,
            shortcuts: [.init("s")], availability: { [unowned self] in needsEditableNote() }
        ) { [unowned self] in retry() }
        commands.add(
            .saveCopy, "Save Copy…", aliases: ["export", "duplicate"], symbol: "doc.on.doc", group: .note,
            availability: { [unowned self] in active?.editor == nil ? .disabled(reason: "Open a note first") : .enabled }
        ) { [unowned self] in saveCopy() }
        commands.add(
            .copyPath, "Copy Relative Path", aliases: ["location"], symbol: "doc.on.clipboard", group: .note,
            isRelevant: { [unowned self] in active != nil }, availability: { [unowned self] in needsNote() }
        ) { [unowned self] in copy(active?.path.string) }
        commands.add(
            .copyWikiLink, "Copy Wiki Link", aliases: ["obsidian link", "reference"], symbol: "link", group: .note,
            isRelevant: { [unowned self] in active != nil }, availability: { [unowned self] in needsNote() }
        ) { [unowned self] in
            guard let active, let vault else { return }
            copy("[[\(WikiLink.target(for: active.path, in: vault.listing))]]")
        }
        commands.add(
            .revealInFinder, "Reveal in Finder", aliases: ["show file"], symbol: "folder", group: .note,
            availability: { [unowned self] in needsNote() }
        ) { [unowned self] in revealInFinder() }
        commands.add(
            .openExternally, "Open in Default App", aliases: ["external editor"], symbol: "arrow.up.forward.app", group: .note,
            availability: { [unowned self] in needsNote() }
        ) { [unowned self] in
            if let active, let vault { NSWorkspace.shared.open(vault.root.url(for: active.path)) }
        }
        commands.add(
            .openInObsidian, "Open in Obsidian", aliases: ["vault app"], symbol: "arrow.up.forward.square", group: .note,
            shortcuts: [.init("o", [.command, .shift])],
            isRelevant: { [unowned self] in active != nil }, availability: { [unowned self] in needsNote() }
        ) { [unowned self] in openInObsidian() }
        commands.add(
            .recoverDrafts, "Recover Drafts", aliases: ["history", "versions", "backup"], symbol: "clock.arrow.circlepath", group: .note
        ) { [unowned self] in showRecovery() }
        commands.add(
            .closeTab, "Close Tab", aliases: ["close note"], symbol: "xmark", group: .note, shortcuts: [.init("w")]
        ) { [unowned self] in
            if let active { Task { await close(active) } } else { panelController?.hide() }
        }
    }

    private func registerNavigationCommands() {
        commands.add(
            .showActions, "Actions", symbol: "command", group: .navigate, shortcuts: [.init("k"), .init("p")]
        ) { [unowned self] in showActions() }
        commands.add(
            .quickSwitcher, "Open Note", aliases: ["quick switcher", "find file", "go to"], symbol: "magnifyingglass",
            group: .navigate, shortcuts: [.init("o")], availability: { [unowned self] in needsVault() }
        ) { [unowned self] in showQuickSwitcher(opener: .quickSwitcher) }
        commands.add(
            .newTab, "New Tab", aliases: ["open in new tab"], symbol: "plus.rectangle.on.rectangle", group: .navigate,
            shortcuts: [.init("t")], availability: { [unowned self] in needsVault() }
        ) { [unowned self] in showQuickSwitcher(opener: .newTab) }
        for (id, title, symbol, key, step) in [
            (CommandID.previousTab, "Previous Tab", "chevron.left", "[", -1), (.nextTab, "Next Tab", "chevron.right", "]", 1),
        ] {
            commands.add(
                id, title, aliases: ["switch tab"], symbol: symbol, group: .navigate,
                shortcuts: [.init(key, [.command, .shift])],
                availability: { [unowned self] in notes.count > 1 ? .enabled : .disabled(reason: "Only one tab is open") }
            ) { [unowned self] in selectNeighbor(step) }
        }
        commands.add(
            .dailyNote, "Daily Note", aliases: ["today", "journal"], symbol: "calendar", group: .navigate,
            shortcuts: [.init("d", [.command, .shift])], availability: { [unowned self] in needsWritableVault() }
        ) { [unowned self] in openDailyNote() }
        commands.add(
            .find, "Find in Note", aliases: ["search text"], symbol: "text.magnifyingglass", group: .navigate,
            shortcuts: [.init("f")], availability: { [unowned self] in needsNote() }
        ) { [unowned self] in performFind(.showFindInterface) }
        commands.add(
            .findNext, "Find Next", aliases: ["next match"], symbol: "arrow.down.circle", group: .navigate,
            shortcuts: [.init("g")], availability: { [unowned self] in needsNote() }
        ) { [unowned self] in performFind(.nextMatch) }
    }

    private func registerInsertCommands() {
        for (id, title, alias, key, emphasis) in [
            (CommandID.bold, "Bold", "strong", "b", Emphasis.bold), (.italic, "Italic", "emphasis", "i", .italic),
        ] {
            commands.add(
                id, title, aliases: [alias, "format"], symbol: id.rawValue, group: .insert,
                shortcuts: [.init(key)], availability: { [unowned self] in needsEditableNote() }
            ) { [unowned self] in active?.editor?.toggle(emphasis) }
        }
        commands.add(
            .toggleTask, "Toggle Task", aliases: ["checkbox", "todo", "done"], symbol: "checkmark.square", group: .insert,
            shortcuts: [.init("l")],
            isRelevant: { [unowned self] in active?.editor?.isTaskAtCursor == true },
            availability: { [unowned self] in
                let editable = needsEditableNote()
                guard editable == .enabled else { return editable }
                return active?.editor?.isTaskAtCursor == true ? .enabled : .disabled(reason: "The cursor isn't on a task")
            }
        ) { [unowned self] in active?.editor?.toggleTaskAtCursor() }
        commands.add(
            .insertLink, "Insert Wiki Link", aliases: ["reference", "[["], symbol: "link.badge.plus", group: .insert,
            availability: { [unowned self] in needsEditableNote() }
        ) { [unowned self] in active?.editor?.textView.insertText("[[", replacementRange: NSRange(location: NSNotFound, length: 0)) }
        commands.add(
            .pasteAsQuote, "Paste as Quote", aliases: ["blockquote", "clipboard"], symbol: "text.quote", group: .insert,
            availability: { [unowned self] in needsEditableNote() }
        ) { [unowned self] in pasteAsQuote() }
        commands.add(
            .insertSource, "Insert Source", aliases: ["paste link", "url", "citation"], symbol: "globe", group: .insert,
            availability: { [unowned self] in needsEditableNote() }
        ) { [unowned self] in insertSource() }
        commands.add(
            .importCapture, "Import Capture", aliases: ["chrome", "clip", "article"], symbol: "tray.and.arrow.down", group: .insert,
            shortcuts: [.init("v", [.command, .shift])],
            availability: { [unowned self] in
                guard preferences.isCaptureEnabled else { return .disabled(reason: "Turn on Chrome capture in Settings") }
                return needsVault()
            }
        ) { [unowned self] in importCapture() }
    }

    private func registerViewAndSettingsCommands() {
        commands.add(
            .toggleExplorer, "Toggle Explorer", aliases: ["sidebar", "files", "folders"], symbol: "sidebar.left", group: .view,
            shortcuts: [.init("s", [.command, .option])], availability: { [unowned self] in needsVault() }
        ) { [unowned self] in toggleExplorer() }
        commands.add(
            .toggleStyling, "Toggle Source Styling", aliases: ["highlight", "syntax", "plain text"], symbol: "textformat", group: .view
        ) { [unowned self] in preferences.isStylingEnabled.toggle() }
        commands.add(
            .adjustOpacity, "Adjust Opacity", aliases: ["transparency", "see through"], symbol: "circle.lefthalf.filled", group: .view
        ) { [unowned self] in showSettings(focusOpacity: true) }
        commands.add(
            .settings, "Settings", aliases: ["preferences", "shortcut", "theme", "font"], symbol: "gearshape", group: .settings,
            shortcuts: [.init(",")]
        ) { [unowned self] in showSettings(focusOpacity: false) }
        commands.add(
            .reconnectVault, "Reconnect Vault", aliases: ["retry"], symbol: "externaldrive", group: .settings,
            availability: { [unowned self] in only(when: vaultError != nil) }
        ) { [unowned self] in Task { await restoreVault() } }
        commands.add(
            .changeVault, "Change Vault…", aliases: ["choose folder", "open vault"], symbol: "folder.badge.gearshape", group: .settings
        ) { [unowned self] in chooseVault() }
        commands.add(
            .clearHistory, "Clear History…", aliases: ["delete versions"], symbol: "trash", group: .settings
        ) { [unowned self] in confirmClearHistory() }
        commands.add(
            .hidePanel, "Hide Margin", aliases: ["close window"], symbol: "eye.slash", group: .settings
        ) { [unowned self] in panelController?.hide() }
        commands.add(
            .quit, "Quit Margin", aliases: ["exit"], symbol: "power", group: .settings, shortcuts: [.init("q")]
        ) { NSApp.terminate(nil) }
    }

    // MARK: Handlers

    private func showActions() {
        if let top = view.overlays.top as? PickerLayer, top.opener == .showActions {
            view.overlays.dismiss(top)
            return
        }
        let commands = commands
        view.overlays.present(PickerLayer(placeholder: "Search actions", placement: .actions, opener: .showActions) { query, show in
            show(commands.sections(matching: query).map { title, items in
                PickerSection(title: title, rows: items.map { command in
                    var reason: String?
                    if case .disabled(let text) = command.availability() { reason = text }
                    return PickerRow(
                        symbol: command.symbol, title: command.title, shortcut: command.shortcuts.first?.label, disabledReason: reason
                    ) { commands.run(command.id) }
                })
            })
        })
    }

    private func showQuickSwitcher(opener: CommandID) {
        if let top = view.overlays.top as? PickerLayer, top.opener == opener {
            view.overlays.dismiss(top)
            return
        }
        guard let vault else { return }
        view.overlays.present(PickerLayer(placeholder: "Find or create a note", placement: .top, opener: opener) { [weak self] query, show in
            guard let self else { return }
            let (search, recent) = (vault.search, recent)
            Task {
                let matches = await Task.detached(priority: .userInitiated) { search.matches(for: query, recent: recent) }.value
                show([PickerSection(title: nil, rows: self.switcherRows(matches, query: query))])
            }
        })
    }

    private func switcherRows(_ matches: [VaultPath], query: String) -> [PickerRow] {
        var rows = matches.map { path in
            PickerRow(symbol: "doc.text", title: path.title, detail: path.parent.isRoot ? nil : path.parent.string) { [weak self] in
                self?.open(path)
            }
        }
        let title = query.trimmingCharacters(in: .whitespaces)
        let isTaken = matches.contains { PathSearch.fold($0.title) == PathSearch.fold(NoteName.removingExtension(title)) }
        if !title.isEmpty, !isTaken {
            rows.append(PickerRow(symbol: "plus", title: "Create “\(title)”") { [weak self] in self?.showNewNote(title: title) })
        }
        return rows
    }

    private func toggleExplorer() {
        view.toggleExplorer()
        if view.isExplorerVisible {
            view.explorer.selectFirstRowIfNeeded()
            view.window?.makeFirstResponder(view.explorer.focusTarget)
        } else {
            panelController?.focusEditor()
        }
    }

    private func performFind(_ action: NSTextFinder.Action) {
        guard let textView = active?.editor?.textView else { return }
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        textView.performTextFinderAction(sender)
    }

    private func copy(_ text: String?) {
        guard let text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func revealInFinder() {
        if let active, let vault { NSWorkspace.shared.activateFileViewerSelecting([vault.root.url(for: active.path)]) }
    }

    private func retry() {
        guard let active else { return }
        Task {
            if hasFailed || active.session == nil { await active.reconcile() }
            await active.session?.save()
            refresh()
        }
    }

    private func openInObsidian() {
        guard let active, let vault, let link = ObsidianLink.open(vault.root.url(for: active.path)) else { return }
        guard NSWorkspace.shared.urlForApplication(toOpen: link) != nil else {
            view.overlays.present(FormSheet.question(
                "Obsidian isn't installed", "Margin works without it. You can show the file in Finder instead.",
                confirm: "Reveal in Finder"
            ) { [weak self] in self?.revealInFinder() })
            return
        }
        Task {
            guard await active.session?.save() ?? true else { return }
            let isKnown = Self.isRegisteredWithObsidian(vault.root.url)
            guard isKnown else {
                view.overlays.present(FormSheet.question(
                    "This folder isn't an Obsidian vault yet",
                    "Open it once in Obsidian with “Open folder as vault”. Until then you can show the file in Finder.",
                    confirm: "Reveal in Finder"
                ) { [weak self] in self?.revealInFinder() })
                return
            }
            NSWorkspace.shared.open(link)
        }
    }

    /// Obsidian creates a .obsidian folder in each vault it has opened. Its own list of vaults is outside the sandbox.
    private static func isRegisteredWithObsidian(_ root: URL) -> Bool {
        var folder = root
        while folder.path != "/" {
            if FileManager.default.fileExists(atPath: folder.appending(path: ".obsidian").path) { return true }
            folder.deleteLastPathComponent()
        }
        return false
    }
}
