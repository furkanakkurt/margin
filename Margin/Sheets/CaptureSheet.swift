import AppKit
import MarginCore

/// Review of clipboard content before it goes into a note. Used for Chrome captures and for a bare link.
final class CaptureSheet: FormSheet {
    enum Destination: Equatable {
        case cursor
        case today
        case concept
    }

    private let titleField = InputField(placeholder: "Page title", label: "Page title")
    private let urlField = InputField(placeholder: "https://", label: "Page address")
    private let conceptField = InputField(placeholder: "Concept title", label: "Concept title")
    private let selectionArea: TextArea
    private let preview = TextArea("", label: "Preview", height: 84, isEditable: false, isMonospaced: true)
    private let conceptRow: NSStackView
    private var insertButton: TextButton!
    private(set) var destination: Destination?

    /// Reports the finished Markdown. The sheet stays open until the caller dismisses it, so a failure loses nothing.
    var onInsert: ((Destination, String, _ conceptTitle: String) -> Void)?

    init(_ capture: Capture, currentNote: String?, conceptsFolder: VaultPath) {
        selectionArea = TextArea(capture.selection, label: "Quote", height: 84)
        conceptRow = .column([
            NSTextField.label("Title in \(conceptsFolder.isRoot ? "the vault" : conceptsFolder.string)", size: 11, weight: .medium, color: Palette.muted),
            conceptField,
        ], spacing: 4)
        destination = currentNote == nil ? nil : .cursor
        super.init(title: "Import Capture", width: 420)
        titleField.text = capture.title
        urlField.text = capture.url
        conceptField.text = capture.suggestedTitle
        focus = titleField.field
        for field in [titleField, urlField, conceptField] {
            field.onChange = { [weak self] _ in self?.refresh() }
            submits(field)
        }
        selectionArea.onChange = { [weak self] in self?.refresh() }

        add("Title", titleField)
        add("Address", urlField)
        add("Quote", selectionArea)
        add("Preview", preview)
        var options: [(String, Destination?)] = [("Append to Today", .today), ("New Concept Note", .concept)]
        options.insert(currentNote.map { ("Insert at Cursor in “\($0)”", .cursor) } ?? ("Choose…", nil), at: 0)
        add("Destination", ChoiceButton(options, selected: destination, label: "Destination") { [weak self] in
            self?.destination = $0
            self?.refresh()
        })
        add(conceptRow)
        addCancelButton()
        insertButton = addButton("Insert", role: .primary) { [weak self] in self?.insert() }
        refresh()
    }

    private var markdown: Result<String, Capture.Problem> {
        let capture = Capture(title: titleField.text, url: urlField.text, selection: selectionArea.text)
        return Result { () throws(Capture.Problem) in try capture.markdown() }
    }

    private func refresh() {
        conceptRow.isHidden = destination != .concept
        switch markdown {
        case .success(let text):
            preview.text = text
            showError(nil)
            insertButton.isEnabled = destination != nil
        case .failure(let problem):
            preview.text = ""
            showError(problem.message)
            insertButton.isEnabled = false
        }
    }

    private func insert() {
        guard insertButton.isEnabled, let destination, case .success(let text) = markdown else { return }
        // Disabled until the caller reports back, so a double click can't insert twice.
        insertButton.isEnabled = false
        onInsert?(destination, text, conceptField.text)
    }

    func fail(_ message: String) {
        showError(message)
        insertButton.isEnabled = true
    }
}
