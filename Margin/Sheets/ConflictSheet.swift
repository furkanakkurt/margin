import AppKit
import MarginCore

/// Shows both versions of a note that changed here and elsewhere.
final class ConflictSheet: FormSheet {
    struct Version {
        let title: String
        let date: Date
        let text: String
    }

    init(
        path: VaultPath, local: Version, disk: Version,
        keepBoth: @escaping () -> Void, compare: @escaping () -> Void,
        saveElsewhere: @escaping () -> Void, useDisk: @escaping () -> Void
    ) {
        super.init(title: "This note changed in two places", width: 420)
        add(NSTextField.paragraph("“\(path.string)” was changed by another app while you had unsaved edits. Nothing has been overwritten."))
        for version in [local, disk] { add(Self.caption(version), Self.preview(version.text, height: 92)) }
        let more = NSStackView.row([
            TextButton("Compare", onClick: compare),
            TextButton("Save Copy Elsewhere…", onClick: saveElsewhere),
            NSStackView.spacer,
        ])
        add(more)
        addCancelButton("Decide Later")
        addButton("Use Disk Version", useDisk)
        addButton("Keep Both", role: .primary, keepBoth)
    }

    static func caption(_ version: Version) -> String {
        "\(version.title) - \(version.date.formatted(date: .abbreviated, time: .standard))"
    }

    static func preview(_ text: String, height: CGFloat) -> TextArea {
        TextArea(String(text.prefix(4_000)), label: "Preview", height: height, isEditable: false, isMonospaced: true)
    }
}

/// Line-by-line differences between two texts.
final class CompareSheet: FormSheet {
    init(_ first: ConflictSheet.Version, _ second: ConflictSheet.Version) {
        super.init(title: "Compare", width: 520)
        add(NSTextField.paragraph("− only in \(first.title.lowercased())   + only in \(second.title.lowercased())"))
        let area = TextArea("", label: "Differences", height: 300, isEditable: false, isMonospaced: true)
        area.textView.textStorage?.setAttributedString(Self.difference(first.text, second.text))
        add(area)
        addButton("Done", role: .primary) { [weak self] in self?.dismiss() }
    }

    private static func difference(_ first: String, _ second: String) -> NSAttributedString {
        let old = first.components(separatedBy: "\n")
        let new = second.components(separatedBy: "\n")
        let result = NSMutableAttributedString()
        func add(_ line: String, _ color: NSColor) {
            result.append(NSAttributedString(string: line + "\n", attributes: [
                .foregroundColor: color, .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            ]))
        }
        // The difference algorithm is quadratic for unrelated texts, so very long notes are shown one after the other.
        guard old.count + new.count < 4_000 else {
            old.forEach { add("− " + $0, Palette.error) }
            new.forEach { add("+ " + $0, Palette.accent) }
            return result
        }
        let changes = new.difference(from: old)
        let removed = Set(changes.removals.map(\.offset))
        let inserted = Set(changes.insertions.map(\.offset))
        var a = 0
        var b = 0
        while a < old.count || b < new.count {
            if removed.contains(a) {
                add("− " + old[a], Palette.error)
                a += 1
            } else if inserted.contains(b) {
                add("+ " + new[b], Palette.accent)
                b += 1
            } else {
                if b < new.count { add("  " + new[b], Palette.muted) }
                a += 1
                b += 1
            }
        }
        return result
    }
}

private extension CollectionDifference.Change {
    var offset: Int {
        switch self {
        case .insert(let offset, _, _), .remove(let offset, _, _): offset
        }
    }
}
