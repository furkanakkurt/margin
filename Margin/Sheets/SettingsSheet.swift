import AppKit
import MarginCore

/// Records a key combination for the global shortcut.
final class HotKeyRecorder: NSButton {
    var onRecord: ((HotKey) -> Void)?
    var onRecordingChange: ((Bool) -> Void)?
    private var isRecording = false
    private var label = ""

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        bezelStyle = .rounded
        target = self
        action = #selector(start)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 130).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    override var acceptsFirstResponder: Bool { true }

    func show(_ hotKey: HotKey?) {
        label = hotKey?.label ?? "Record Shortcut"
        if !isRecording { title = label }
        setAccessibilityLabel("Global shortcut: \(hotKey?.label ?? "off")")
    }

    @objc private func start() {
        window?.makeFirstResponder(self)
        isRecording = true
        title = "Type a shortcut"
        onRecordingChange?(true)
    }

    private func stop() {
        guard isRecording else { return }
        isRecording = false
        title = label
        onRecordingChange?(false)
    }

    override func resignFirstResponder() -> Bool {
        stop()
        return super.resignFirstResponder()
    }

    private func record(_ event: NSEvent) -> Bool {
        guard isRecording else { return false }
        let isPlainEscape = event.keyCode == 53 && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        if isPlainEscape {
            stop()
        } else if let hotKey = HotKey(event: event) {
            stop()
            onRecord?(hotKey)
        } else {
            title = "Add ⌃ or ⌘"
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if !record(event) { super.keyDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        record(event) || super.performKeyEquivalent(with: event)
    }
}

final class SettingsSheet: FormSheet {
    struct Actions {
        var bindHotKey: (HotKey?) -> String?
        var suspendHotKey: (Bool) -> Void
        var changeVault: () -> Void
        var pickFolder: (_ alternative: PickerRow?, _ completion: @escaping (VaultPath) -> Void) -> Void
        var clearHistory: () -> Void
        var showRecovery: () -> Void
    }

    private let preferences: Preferences

    init(preferences: Preferences, hotKey: HotKeyService, vault: OpenVault?, focusOpacity: Bool, actions: Actions) {
        self.preferences = preferences
        super.init(title: "Settings", width: 440)
        addShortcut(hotKey, actions)
        addAppearance(focusOpacity: focusOpacity)
        addVault(vault, actions)
        addCapture()
        addRecovery(actions)
        addButton("Done", role: .primary) { [weak self] in self?.dismiss() }
    }

    private func addSection(_ title: String) {
        if !body.arrangedSubviews.isEmpty { add(Divider()) }
        add(NSTextField.label(title, size: 12, weight: .semibold))
    }

    private func addSetting(_ title: String, _ controls: NSView...) {
        let label = NSTextField.label(title)
        label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        add(NSStackView.row([label, NSStackView.spacer] + controls))
    }

    private func addToggle(_ title: String, isOn: Bool, _ onChange: @escaping (Bool) -> Void) {
        let toggle = ActionSwitch(onChange: onChange)
        toggle.state = isOn ? .on : .off
        toggle.setAccessibilityLabel(title)
        addSetting(title, toggle)
    }

    private func addShortcut(_ service: HotKeyService, _ actions: Actions) {
        addSection("Global shortcut")
        let recorder = HotKeyRecorder()
        let message = NSTextField.paragraph(service.failure?.message ?? "", color: Palette.error)
        message.isHidden = service.failure == nil
        func bind(_ hotKey: HotKey?) {
            let problem = actions.bindHotKey(hotKey)
            message.stringValue = problem ?? ""
            message.isHidden = problem == nil
            recorder.show(service.current)
        }
        recorder.show(service.current)
        recorder.onRecord = bind
        recorder.onRecordingChange = actions.suspendHotKey
        addSetting("Show or hide Margin", recorder)
        add(message)
        add(NSStackView.row([
            NSStackView.spacer,
            TextButton("Reset to \(HotKey.standard.label)") { bind(.standard) },
            TextButton("Turn Off") { bind(nil) },
        ]))
    }

    private func addAppearance(focusOpacity: Bool) {
        addSection("Appearance")
        let preferences = preferences
        addSetting("Theme", ChoiceButton(Theme.allCases.map { ($0.rawValue, $0) }, selected: preferences.theme, label: "Theme") {
            preferences.theme = $0
        })
        let size = LabeledSlider(
            value: preferences.fontSize, range: Preferences.fontSizes, step: 1, label: "Font size", format: { "\(Int($0)) pt" }
        ) { preferences.fontSize = $0 }
        addSetting("Font size", size)
        let opacity = LabeledSlider(
            value: preferences.opacity, range: Preferences.opacities, step: 0.05, label: "Background opacity",
            format: { "\(Int(($0 * 100).rounded())) %" }
        ) { preferences.opacity = $0 }
        addSetting("Background opacity", opacity)
        addToggle("Highlight Markdown", isOn: preferences.isStylingEnabled) { preferences.isStylingEnabled = $0 }
        if focusOpacity { focus = opacity.slider }
    }

    private func addVault(_ vault: OpenVault?, _ actions: Actions) {
        addSection("Vault")
        let name = NSTextField.label(vault?.root.url.path ?? "No folder chosen", size: 11, color: Palette.muted)
        name.lineBreakMode = .byTruncatingHead
        name.toolTip = name.stringValue
        add(NSStackView.row([name, NSStackView.spacer, TextButton("Change…", onClick: actions.changeVault)]))
        guard let vault else { return }

        let preferences = preferences
        func label(_ path: VaultPath) -> String { path.isRoot ? vault.root.url.lastPathComponent : path.string }
        func folderRow(
            _ title: String, _ folder: String, alternative: (title: String, choose: () -> Void)? = nil, _ store: @escaping (VaultPath) -> Void
        ) {
            weak var button: TextButton?
            func show(_ folder: String) {
                button?.title = folder
                button?.setAccessibilityLabel("\(title): \(folder)")
                button?.invalidateIntrinsicContentSize()
            }
            let created = TextButton(folder) {
                let first = alternative.map { alternative in
                    PickerRow(symbol: "arrow.uturn.backward", title: alternative.title) {
                        alternative.choose()
                        show(alternative.title)
                    }
                }
                actions.pickFolder(first) { picked in
                    store(picked)
                    show(label(picked))
                }
            }
            button = created
            show(folder)
            addSetting(title, created)
        }
        let templates = [("None", VaultPath?.none)] + vault.listing.notes
            .map(\.path)
            .filter { $0.string.localizedCaseInsensitiveContains("template") }
            .map { ($0.linkTarget, VaultPath?.some($0)) }
        folderRow("New notes", label(preferences.newNoteFolder)) { preferences.newNoteFolder = $0 }
        addSetting("Note template", ChoiceButton(templates, selected: preferences.noteTemplate, label: "Note template") {
            preferences.noteTemplate = $0
        })
        folderRow("Daily notes", label(preferences.dailyFolder)) { preferences.dailyFolder = $0 }
        addSetting("Daily note name", ChoiceButton(
            DailyNote.Format.allCases.map { ($0.rawValue, $0) }, selected: preferences.dailyFormat, label: "Daily note name"
        ) { preferences.dailyFormat = $0 })
        addSetting("Daily template", ChoiceButton(templates, selected: preferences.dailyTemplate, label: "Daily template") {
            preferences.dailyTemplate = $0
        })
        folderRow("Concept notes", label(preferences.conceptsFolder)) { preferences.conceptsFolder = $0 }
        let obsidian = "Same as Obsidian"
        folderRow(
            "Pasted images", preferences.imageFolder.map(label) ?? obsidian,
            alternative: (obsidian, { preferences.imageFolder = nil })
        ) { preferences.imageFolder = $0 }
        add(NSTextField.paragraph("Templates are notes with “template” in their path. {{title}}, {{date}} and {{time}} are filled in once."))
    }

    private func addCapture() {
        addSection("Chrome capture")
        addToggle("Import captures from the clipboard", isOn: preferences.isCaptureEnabled) { [preferences] in
            preferences.isCaptureEnabled = $0
        }
        add(NSTextField.paragraph(
            "Needs the ChromeCapture extension. Margin reads the clipboard only when you choose Import Capture (⇧⌘V)."
        ))
    }

    private func addRecovery(_ actions: Actions) {
        addSection("Recovery")
        add(NSTextField.paragraph(
            "Unsaved edits and replaced versions are kept as plain text on this Mac, up to 10 versions per note, 7 days and 100 MB."
        ))
        add(NSStackView.row([
            TextButton("Show Recovery", onClick: actions.showRecovery),
            TextButton("Clear History…", role: .destructive, onClick: actions.clearHistory),
            NSStackView.spacer,
        ]))
    }
}

private final class ActionSwitch: NSSwitch {
    private let onChange: (Bool) -> Void

    init(onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        super.init(frame: .zero)
        controlSize = .small
        target = self
        action = #selector(changed)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    @objc private func changed() { onChange(state == .on) }
}

private final class LabeledSlider: NSStackView {
    let slider = NSSlider()
    private let value = NSTextField.label(size: 11, color: Palette.muted)
    private let format: (Double) -> String
    private let onChange: (Double) -> Void

    init(
        value: Double, range: ClosedRange<Double>, step: Double, label: String,
        format: @escaping (Double) -> String, onChange: @escaping (Double) -> Void
    ) {
        self.format = format
        self.onChange = onChange
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.numberOfTickMarks = Int(((range.upperBound - range.lowerBound) / step).rounded()) + 1
        slider.allowsTickMarkValuesOnly = true
        slider.controlSize = .small
        slider.doubleValue = value
        slider.target = self
        slider.action = #selector(changed)
        slider.setAccessibilityLabel(label)
        let width = slider.widthAnchor.constraint(equalToConstant: 130)
        width.priority = .belowWindowSize
        NSLayoutConstraint.activate([width, slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 80)])
        self.value.stringValue = format(value)
        self.value.widthAnchor.constraint(equalToConstant: 38).isActive = true
        addArrangedSubview(slider)
        addArrangedSubview(self.value)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Margin builds its views in code") }

    @objc private func changed() {
        value.stringValue = format(slider.doubleValue)
        onChange(slider.doubleValue)
    }
}
