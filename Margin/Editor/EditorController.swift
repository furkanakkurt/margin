import AppKit
import MarginCore

/// One note's text view with its own undo history, selection and scroll position.
@MainActor
final class EditorController: NSObject, DocumentEditor, NSTextViewDelegate {
    let scrollView = NSScrollView()
    let textView: EditorTextView
    let styler = MarkdownStyler()

    var onEdit: (() -> Void)?
    var onEscape: (() -> Void)?
    var onOpenLink: ((String) -> Void)?
    var onCompletionChange: ((WikiLink.Completion?) -> Void)?
    var onCompletionCommand: ((Selector) -> Bool)?
    var onCompositionEnd: (() -> Void)?
    var onPasteImages: (([PastedImage]) -> Void)?
    var indentation: () -> Indentation = { Indentation() }

    private let titleLabel = NSTextField.label(size: 20, weight: .semibold)
    private let history = UndoManager()
    private var isReplacing = false
    private(set) var completion: WikiLink.Completion?

    init(title: String, text: String, isEditable: Bool, fontSize: CGFloat, isStyled: Bool) {
        textView = EditorTextView.make(styler: styler)
        super.init()
        styler.fontSize = fontSize
        styler.isEnabled = isStyled
        textView.delegate = self
        textView.events = self
        textView.isEditable = isEditable

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.findBarPosition = .aboveContent
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // Drawn inside the top inset, so the title scrolls with the note without being part of its text.
        textView.textContainerInset = NSSize(width: Metrics.editorMargin, height: 52)
        textView.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: Metrics.editorMargin),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: textView.trailingAnchor, constant: -Metrics.editorMargin),
            titleLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: 14),
        ])
        setTitle(title)
        load(text)
    }

    func setTitle(_ title: String) {
        titleLabel.stringValue = title
        titleLabel.toolTip = title
    }

    private func load(_ text: String) {
        isReplacing = true
        defer { isReplacing = false }
        let attributes = styler.baseAttributes
        textView.typingAttributes = attributes
        textView.defaultParagraphStyle = attributes[.paragraphStyle] as? NSParagraphStyle
        textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attributes))
        history.removeAllActions()
    }

    // MARK: DocumentEditor

    var text: String { textView.string }
    var isComposing: Bool { textView.hasMarkedText() }

    func replaceText(_ text: String) {
        let caret = textView.selectedRange().location
        let top = firstVisibleCharacter
        load(text)
        setCompletion(nil)
        restore(caret: caret, firstVisibleCharacter: top)
    }

    // MARK: Position

    var caret: Int { textView.selectedRange().location }

    var firstVisibleCharacter: Int {
        let visible = textView.visibleRect
        guard visible.minY > 0 else { return 0 }
        return textView.characterIndexForInsertion(at: NSPoint(x: Metrics.editorMargin, y: visible.minY + 1))
    }

    func restore(caret: Int, firstVisibleCharacter: Int) {
        let text = textView.string as NSString
        let location = min(max(caret, 0), text.length)
        let isInsideCharacter = location < text.length
            && text.rangeOfComposedCharacterSequence(at: location).location != location
        textView.setSelectedRange(NSRange(
            location: isInsideCharacter ? text.rangeOfComposedCharacterSequence(at: location).location : location, length: 0
        ))
        scroll(toCharacter: min(firstVisibleCharacter, text.length))
    }

    private func scroll(toCharacter index: Int) {
        guard index > 0, let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: index),
              let range = NSTextRange(location: content.documentRange.location, end: location) else { return }
        layout.ensureLayout(for: range)
        guard let fragment = layout.textLayoutFragment(for: location) else { return }
        let top = fragment.layoutFragmentFrame.minY + textView.textContainerOrigin.y
        textView.scroll(NSPoint(x: 0, y: top))
    }

    // MARK: Editing

    /// Applies a change as a single undo step.
    func apply(_ edit: TextEdit) {
        guard textView.isEditable, !isComposing,
              textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        textView.breakUndoCoalescing()
        history.beginUndoGrouping()
        textView.textStorage?.replaceCharacters(
            in: edit.range, with: NSAttributedString(string: edit.replacement, attributes: styler.baseAttributes)
        )
        textView.didChangeText()
        history.endUndoGrouping()
        textView.breakUndoCoalescing()
        textView.setSelectedRange(edit.selection)
        textView.scrollRangeToVisible(edit.selection)
    }

    func insertAtCursor(_ text: String) {
        let selection = textView.selectedRange()
        apply(TextEdit(
            range: selection, replacement: text,
            selection: NSRange(location: selection.location + text.utf16.count, length: 0)
        ))
    }

    /// Inserts a block at the cursor with the blank lines that keep it apart from the text around it.
    func insertBlock(_ block: String) {
        let selection = textView.selectedRange()
        let text = textView.string as NSString
        var insertion = MarkdownEditing.separated(block, after: text.substring(to: selection.location))
        let rest = text.substring(from: NSMaxRange(selection))
        if !rest.isEmpty { insertion += rest.hasPrefix("\n\n") ? "" : rest.hasPrefix("\n") ? "\n" : "\n\n" }
        insertAtCursor(insertion)
    }

    func append(_ block: String) {
        let text = textView.string
        let end = NSRange(location: text.utf16.count, length: 0)
        let insertion = MarkdownEditing.separated(block, after: text) + "\n"
        apply(TextEdit(
            range: end, replacement: insertion,
            selection: NSRange(location: end.location + insertion.utf16.count, length: 0)
        ))
    }

    var isTaskAtCursor: Bool { toggleEdit(at: caret) != nil }

    func toggleTaskAtCursor() {
        if let edit = toggleEdit(at: caret) { apply(edit) }
    }

    func toggle(_ emphasis: Emphasis) {
        guard let edit = MarkdownEditing.toggle(
            emphasis, in: textView.string as NSString, selection: textView.selectedRange(), lines: styler.lines
        ) else { return }
        applyIfChanged(edit)
    }

    /// Some edits only move the cursor. That is not a change to undo or save.
    private func applyIfChanged(_ edit: TextEdit) {
        if (textView.string as NSString).substring(with: edit.range) == edit.replacement {
            textView.setSelectedRange(edit.selection)
        } else {
            apply(edit)
        }
    }

    private func toggleEdit(at index: Int) -> TextEdit? {
        MarkdownEditing.toggleTask(
            in: textView.string as NSString, at: index, lines: styler.lines, selection: textView.selectedRange()
        )
    }

    // MARK: Styling

    func restyle(fontSize: CGFloat, isStyled: Bool) {
        guard fontSize != styler.fontSize || isStyled != styler.isEnabled else { return }
        styler.fontSize = fontSize
        styler.isEnabled = isStyled
        let attributes = styler.baseAttributes
        textView.typingAttributes = attributes
        if let storage = textView.textStorage {
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
    }

    func showImages(from store: ImageStore, resolve: @escaping (String) -> VaultPath?) {
        styler.images = store
        styler.resolveImage = resolve
        refreshImages()
    }

    /// Lays out the lines again that show `image`, or all lines with images.
    func refreshImages(_ image: VaultPath? = nil) {
        guard !isComposing else { return }
        let text = textView.string as NSString
        var start = 0
        while start < text.length {
            let match = text.range(of: "![", range: NSRange(location: start, length: text.length - start))
            guard match.location != NSNotFound else { return }
            let line = text.lineRange(for: match)
            if image == nil || styler.images(in: text.substring(with: line)).contains(where: { $0 == image }) { refreshStyling(in: line) }
            start = NSMaxRange(line)
        }
    }

    private func refreshStyling(in range: NSRange) {
        guard let storage = textView.textStorage else { return }
        let bounded = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        guard bounded.length > 0 else { return }
        storage.beginEditing()
        storage.edited(.editedAttributes, range: bounded, changeInLength: 0)
        storage.endEditing()
    }

    // MARK: NSTextViewDelegate

    func undoManager(for view: NSTextView) -> UndoManager? { history }

    func textDidChange(_ notification: Notification) {
        if let stale = styler.takeStaleRange() { refreshStyling(in: stale) }
        guard !isReplacing, !isComposing else { return }
        onEdit?()
        updateCompletion()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if completion != nil { updateCompletion() }
    }

    // MARK: Link completion

    private func updateCompletion() {
        let selection = textView.selectedRange()
        guard selection.length == 0, !isComposing, !styler.lines.state(at: selection.location).isCode else {
            setCompletion(nil)
            return
        }
        let line = styler.lines.lineRange(at: selection.location)
        setCompletion(WikiLink.completion(
            in: (textView.string as NSString).substring(with: line), lineStart: line.location, cursor: selection.location
        ))
    }

    private func setCompletion(_ new: WikiLink.Completion?) {
        guard new != completion else { return }
        completion = new
        onCompletionChange?(new)
    }

    func cancelCompletion() { setCompletion(nil) }

    func complete(with target: String) {
        guard let completion else { return }
        setCompletion(nil)
        let insertion = target + (completion.isClosed ? "" : "]]")
        let end = completion.range.location + insertion.utf16.count
        apply(TextEdit(range: completion.range, replacement: insertion, selection: NSRange(location: end, length: 0)))
        setCompletion(nil)
    }

    /// Where the caret is, in the coordinates of `view`.
    func caretRect(in view: NSView) -> NSRect? {
        guard let window = textView.window else { return nil }
        let onScreen = textView.firstRect(forCharacterRange: NSRange(location: caret, length: 0), actualRange: nil)
        return view.convert(window.convertFromScreen(onScreen), from: nil)
    }
}

extension EditorController: EditorTextViewDelegate {
    func editor(clickedCharacterAt index: Int, isCommandClick: Bool) -> Bool {
        let text = textView.string as NSString
        if isCommandClick {
            let line = styler.lines.lineRange(at: index)
            guard !styler.lines.state(at: index).isCode,
                  let link = WikiLink.link(in: text.substring(with: line), lineStart: line.location, at: index) else { return false }
            onOpenLink?(link.target)
            return true
        }
        guard textView.isEditable, let box = MarkdownEditing.checkboxRange(in: text, at: index, lines: styler.lines),
              index > box.location, index < NSMaxRange(box), let edit = toggleEdit(at: index) else { return false }
        apply(edit)
        return true
    }

    func editorPressedReturn() -> Bool {
        guard let edit = MarkdownEditing.newline(
            in: textView.string as NSString, selection: textView.selectedRange(), lines: styler.lines
        ) else { return false }
        apply(edit)
        return true
    }

    func editorPressedTab(_ change: LevelChange) -> Bool {
        guard textView.isEditable, let edit = MarkdownEditing.changeLevel(
            change, in: textView.string as NSString, selection: textView.selectedRange(),
            lines: styler.lines, indentation: indentation()
        ) else { return false }
        applyIfChanged(edit)
        return true
    }

    func editorPressedEscape() {
        if completion != nil {
            cancelCompletion()
        } else if scrollView.isFindBarVisible {
            scrollView.isFindBarVisible = false
            textView.window?.makeFirstResponder(textView)
        } else {
            onEscape?()
        }
    }

    func editorOfferedToCompletion(_ command: Selector) -> Bool {
        completion != nil && onCompletionCommand?(command) == true
    }

    func editorCompositionEnded() {
        onCompositionEnd?()
    }

    func editorPasted(_ images: [PastedImage]) {
        onPasteImages?(images)
    }
}
