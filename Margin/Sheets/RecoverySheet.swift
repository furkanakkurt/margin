import AppKit
import MarginCore

/// Lists unsaved drafts and versions kept from other programs.
final class RecoverySheet: FormSheet {
    struct Actions {
        var restore: (Draft) -> Void
        var compare: (Draft) -> Void
        var export: (Data, VaultPath) -> Void
        var discardDraft: (Draft) -> Void
        var discardVersion: (RetainedVersion) -> Void
    }

    init(drafts: [Draft], versions: [RetainedVersion], vaultID: String, actions: Actions) {
        super.init(title: "Recovery", width: 440)
        add(NSTextField.paragraph(
            "Margin keeps plain-text copies on this Mac: edits that didn't reach a note, versions it replaced, "
                + "and versions from other apps that a save would have displaced."
        ))
        if drafts.isEmpty && versions.isEmpty {
            add(NSTextField.label("Nothing to recover.", color: Palette.text))
        }
        if !drafts.isEmpty { addHeader("Unsaved edits") }
        for draft in drafts {
            let isHere = draft.vault == vaultID
            var buttons: [NSView] = []
            if isHere {
                buttons.append(TextButton("Restore as Copy") { actions.restore(draft) })
                buttons.append(TextButton("Compare") { actions.compare(draft) })
            }
            buttons.append(TextButton("Export…") { actions.export(draft.contents, draft.path) })
            buttons.append(TextButton("Discard", role: .destructive) { actions.discardDraft(draft) })
            addEntry(draft.path, isHere ? nil : "Vault: \(draft.vaultName)", draft.saved, buttons)
        }
        let others = versions.filter { $0.kind != .previous }
        if !others.isEmpty { addHeader("Kept versions") }
        for version in others {
            let note = version.kind == .unexpected ? "Written by another app" : "Replaced by the disk version"
            addEntry(version.path, note, version.saved, [
                TextButton("Export…") { actions.export(version.contents, version.path) },
                TextButton("Discard", role: .destructive) { actions.discardVersion(version) },
            ])
        }
        let previous = versions.filter { $0.kind == .previous }
        if !previous.isEmpty { addHeader("Earlier versions") }
        for version in previous.prefix(50) {
            addEntry(version.path, nil, version.saved, [
                TextButton("Export…") { actions.export(version.contents, version.path) },
            ])
        }
        addButton("Done", role: .primary) { [weak self] in self?.dismiss() }
    }

    private func addHeader(_ title: String) {
        add(NSTextField.label(title, size: 11, weight: .semibold, color: Palette.muted))
    }

    private func addEntry(_ path: VaultPath, _ note: String?, _ date: Date, _ buttons: [NSView]) {
        let detail = [date.formatted(date: .abbreviated, time: .standard), note].compactMap { $0 }.joined(separator: " - ")
        let title = NSTextField.label(path.string, size: 12, weight: .medium)
        title.lineBreakMode = .byTruncatingMiddle
        title.toolTip = path.string
        add(NSStackView.column([
            title,
            NSTextField.label(detail, size: 11, color: Palette.muted),
            NSStackView.row(buttons + [NSStackView.spacer], spacing: 6),
        ], spacing: 4))
    }
}
