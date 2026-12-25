import AppKit
import MarginCore

struct NewNoteRequest {
    var path: VaultPath
    var template: VaultPath?
}

/// Title, folder and template for a new note, with a live preview of the path. Nothing is written until Create.
final class NewNoteSheet: FormSheet {
    private let titleField = InputField(placeholder: "Title", label: "Note title")
    private let pathLabel = NSTextField.label(size: 11, color: Palette.muted)
    private var folderButton: TextButton!
    private var createButton: TextButton!
    private var openButton: TextButton!
    private var suggestButton: TextButton!
    private let root: VaultRoot
    private var folder: VaultPath
    private var template: VaultPath?
    private var suggestion: String?

    var onCreate: ((NewNoteRequest) -> Void)?
    var onOpenExisting: ((VaultPath) -> Void)?
    var onPickFolder: ((@escaping (VaultPath) -> Void) -> Void)?

    init(heading: String = "New Note", title: String, folder: VaultPath, root: VaultRoot, templates: [VaultPath], template: VaultPath?) {
        self.root = root
        self.folder = folder
        self.template = template
        super.init(title: heading)
        titleField.text = title
        titleField.onChange = { [weak self] _ in self?.validate() }
        submits(titleField)
        focus = titleField.field
        add("Title", titleField)

        folderButton = TextButton("") { [weak self] in
            self?.onPickFolder? { folder in
                self?.folder = folder
                self?.validate()
            }
        }
        add("Folder", NSStackView.row([folderButton, NSStackView.spacer]))
        if !templates.isEmpty {
            let options = [("None", VaultPath?.none)] + templates.map { ($0.linkTarget, VaultPath?.some($0)) }
            add("Template", ChoiceButton(options, selected: template, label: "Template") { [weak self] in self?.template = $0 })
        }
        pathLabel.lineBreakMode = .byTruncatingMiddle
        add(pathLabel)

        addCancelButton()
        openButton = addButton("Open Existing") { [weak self] in
            guard let self, let path = proposedPath else { return }
            dismiss()
            onOpenExisting?(path)
        }
        suggestButton = addButton("") { [weak self] in
            guard let self, let suggestion else { return }
            titleField.text = NoteName.removingExtension(suggestion)
            validate()
        }
        createButton = addButton("Create", role: .primary) { [weak self] in
            guard let self, let path = proposedPath else { return }
            onCreate?(NewNoteRequest(path: path, template: self.template))
        }
        validate()
    }

    private var proposedPath: VaultPath? {
        (try? NoteName.fileName(forTitle: titleField.text)).flatMap(folder.appending)
    }

    /// Runs on every change, and again when another program took the name first.
    func validate() {
        folderButton.title = folder.isRoot ? root.url.lastPathComponent : folder.string
        folderButton.invalidateIntrinsicContentSize()
        openButton.isHidden = true
        suggestButton.isHidden = true
        createButton.isEnabled = false
        showError(nil)
        do throws(NoteName.Problem) {
            let name = try NoteName.fileName(forTitle: titleField.text)
            guard let path = folder.appending(name) else { return }
            pathLabel.stringValue = path.string
            guard isTaken(path) else {
                createButton.isEnabled = true
                return
            }
            suggestion = NoteName.numbered(name) { folder.appending($0).map(isTaken) ?? true }
            showError("A note with this name already exists in this folder.")
            openButton.isHidden = false
            suggestButton.title = "Use “\(NoteName.removingExtension(suggestion ?? ""))”"
            suggestButton.invalidateIntrinsicContentSize()
            suggestButton.isHidden = suggestion == nil
        } catch {
            pathLabel.stringValue = ""
            showError(error == .empty ? nil : error.message)
        }
    }

    private func isTaken(_ path: VaultPath) -> Bool { (try? root.exists(path)) ?? false }
}

final class NewFolderSheet: FormSheet {
    init(parent: VaultPath, root: VaultRoot, onCreate: @escaping (VaultPath) throws -> Void) {
        super.init(title: "New Folder", width: 340)
        let field = InputField(placeholder: "Folder name")
        let place = NSTextField.label("In \(parent.isRoot ? root.url.lastPathComponent : parent.string)", size: 11, color: Palette.muted)
        submits(field)
        focus = field.field
        field.onChange = { [weak self] _ in self?.showError(nil) }
        add(field)
        add(place)
        addCancelButton()
        addButton("Create", role: .primary) { [weak self] in
            do {
                guard let path = parent.appending(try NoteName.folderName(for: field.text)) else { return }
                try onCreate(path)
                self?.dismiss()
            } catch VaultError.alreadyExists {
                self?.showError("A folder or file with this name already exists.")
            } catch {
                self?.showError(error.localizedDescription)
            }
        }
    }
}
