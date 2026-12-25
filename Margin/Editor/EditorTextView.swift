import AppKit
import MarginCore

@MainActor
protocol EditorTextViewDelegate: AnyObject {
    /// Return true when the event was used, for example to toggle a checkbox.
    func editor(clickedCharacterAt index: Int, isCommandClick: Bool) -> Bool
    func editorPressedReturn() -> Bool
    func editorPressedTab(_ change: LevelChange) -> Bool
    func editorPressedEscape()
    /// Up, down, Return, Tab and Escape while link completions are visible.
    func editorOfferedToCompletion(_ command: Selector) -> Bool
    func editorCompositionEnded()
    func editorPasted(_ images: [PastedImage])
}

final class EditorTextView: NSTextView {
    weak var events: (any EditorTextViewDelegate)?
    var pasteboard = NSPasteboard.general

    static func make(styler: MarkdownStyler) -> EditorTextView {
        let content = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.textContainer = container
        layout.delegate = styler
        content.addTextLayoutManager(layout)
        content.delegate = styler
        content.textStorage?.delegate = styler
        let view = EditorTextView(frame: .zero, textContainer: container)
        view.configure()
        return view
    }

    private func configure() {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        smartInsertDeleteEnabled = false
        inlinePredictionType = .no
        if #available(macOS 15.0, *) { writingToolsBehavior = .none }
        drawsBackground = false
        insertionPointColor = Palette.accent
        selectedTextAttributes = [.backgroundColor: Palette.selection]
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = .width
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        setAccessibilityLabel("Note text")
    }

    override func paste(_ sender: Any?) {
        let images = isEditable ? PastedImage.read(from: pasteboard) : []
        if images.isEmpty { super.paste(sender) } else { events?.editorPasted(images) }
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste), isEditable, pasteboard.availableType(from: PastedImage.types) != nil { return true }
        return super.validateUserInterfaceItem(item)
    }

    override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let text = pasteboard.string(forType: .string) else {
            return super.readSelection(from: pasteboard, type: type)
        }
        insertText(NoteFormat.normalizingNewlines(text), replacementRange: selectedRange())
        return true
    }

    // Plain text only, so a drop can't insert a file's contents or an attachment.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        if event.clickCount == 1,
           events?.editor(clickedCharacterAt: index, isCommandClick: event.modifierFlags.contains(.command)) == true {
            return
        }
        super.mouseDown(with: event)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func insertNewline(_ sender: Any?) {
        if events?.editorPressedReturn() != true { super.insertNewline(sender) }
    }

    override func insertTab(_ sender: Any?) {
        if events?.editorPressedTab(.deeper) != true { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if events?.editorPressedTab(.shallower) != true { super.insertBacktab(sender) }
    }

    override func doCommand(by selector: Selector) {
        if events?.editorOfferedToCompletion(selector) == true { return }
        super.doCommand(by: selector)
    }

    override func cancelOperation(_ sender: Any?) {
        events?.editorPressedEscape()
    }

    override func unmarkText() {
        let wasComposing = hasMarkedText()
        super.unmarkText()
        if wasComposing { events?.editorCompositionEnded() }
    }
}
