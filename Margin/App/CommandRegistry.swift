import AppKit

struct KeyShortcut: Equatable {
    let key: String
    let modifiers: NSEvent.ModifierFlags

    init(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    var label: String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + (key == "\r" ? "↩" : key.uppercased())
    }
}

enum CommandGroup: String, CaseIterable {
    case note = "Note"
    case navigate = "Navigate"
    case insert = "Insert"
    case view = "View"
    case settings = "Settings"
}

enum CommandID: String, CaseIterable {
    case newNote, newFolder, save, retrySave, saveCopy, resolveConflict, locateNote, closeTab
    case copyPath, copyWikiLink, revealInFinder, openExternally, openInObsidian, recoverDrafts
    case showActions, quickSwitcher, newTab, previousTab, nextTab, dailyNote, find, findNext
    case bold, italic, toggleTask, insertLink, importCapture, pasteAsQuote, insertSource
    case toggleExplorer, toggleStyling, adjustOpacity
    case settings, changeVault, reconnectVault, clearHistory, hidePanel, quit
}

struct Command {
    enum Availability: Equatable {
        case enabled
        case disabled(reason: String)
        /// Left out of menus and Actions, for example Retry Save while nothing failed.
        case hidden
    }

    let id: CommandID
    let title: String
    let aliases: [String]
    let symbol: String
    let group: CommandGroup
    let shortcuts: [KeyShortcut]
    /// Listed first in Actions when this returns true.
    let isRelevant: @MainActor () -> Bool
    let availability: @MainActor () -> Availability
    let run: @MainActor () -> Void
}

/// The single list of commands behind the menus, toolbar buttons, context menus and Actions.
@MainActor
final class CommandRegistry: NSObject, NSMenuItemValidation {
    private(set) var commands: [Command] = []
    /// Lets the workspace veto shortcuts while a sheet is open.
    var isBlocked: (CommandID) -> Bool = { _ in false }
    var willRun: (CommandID) -> Void = { _ in }

    func add(
        _ id: CommandID, _ title: String, aliases: [String] = [], symbol: String, group: CommandGroup,
        shortcuts: [KeyShortcut] = [],
        isRelevant: @escaping @MainActor () -> Bool = { false },
        availability: @escaping @MainActor () -> Command.Availability = { .enabled },
        run: @escaping @MainActor () -> Void
    ) {
        precondition(!commands.contains { $0.id == id }, "duplicate command \(id)")
        commands.append(Command(
            id: id, title: title, aliases: aliases, symbol: symbol, group: group, shortcuts: shortcuts,
            isRelevant: isRelevant, availability: availability, run: run
        ))
    }

    subscript(id: CommandID) -> Command {
        commands.first { $0.id == id }!
    }

    @discardableResult
    func run(_ id: CommandID) -> Bool {
        let command = self[id]
        guard command.availability() == .enabled, !isBlocked(id) else { return false }
        willRun(id)
        command.run()
        return true
    }

    /// Commands for the Actions list. With an empty query the relevant ones come first, in a group of their own.
    func sections(matching query: String) -> [(title: String, commands: [Command])] {
        let visible = commands.filter { $0.availability() != .hidden && $0.id != .showActions }
        let needle = query.trimmingCharacters(in: .whitespaces)
        if !needle.isEmpty {
            let matches = visible.filter { command in
                ([command.title] + command.aliases).contains {
                    $0.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
            let byPrefix = matches.filter { $0.title.lowercased().hasPrefix(needle.lowercased()) }
            let others = matches.filter { match in !byPrefix.contains { $0.id == match.id } }
            return matches.isEmpty ? [] : [("Results", byPrefix + others)]
        }
        let relevant = visible.filter { $0.isRelevant() }
        let groups = CommandGroup.allCases.map { group in
            (group.rawValue, visible.filter { command in
                command.group == group && !relevant.contains { $0.id == command.id }
            })
        }
        return ([("Suggested", relevant)] + groups).filter { !$0.1.isEmpty }
    }

    // MARK: Menus

    func menuItem(_ id: CommandID) -> NSMenuItem {
        menuItem(id, shortcut: self[id].shortcuts.first)
    }

    private func menuItem(_ id: CommandID, shortcut: KeyShortcut?) -> NSMenuItem {
        let command = self[id]
        let item = NSMenuItem(title: command.title, action: #selector(performMenuItem), keyEquivalent: shortcut?.key ?? "")
        item.keyEquivalentModifierMask = shortcut?.modifiers ?? []
        item.target = self
        item.representedObject = id.rawValue
        return item
    }

    func mainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        add("Margin", [menuItem(.settings), .separator(), menuItem(.hidePanel), menuItem(.quit)])
        for group in CommandGroup.allCases where group != .settings {
            if group == .insert { add("Edit", Self.editItems()) }
            let items = commands.filter { $0.group == group }.flatMap { command in
                command.shortcuts.isEmpty
                    ? [menuItem(command.id)]
                    : command.shortcuts.enumerated().map { index, shortcut in
                        let item = menuItem(command.id, shortcut: shortcut)
                        item.isHidden = index > 0
                        item.allowsKeyEquivalentWhenHidden = true
                        return item
                    }
            }
            add(group.rawValue, items)
        }
        return main
    }

    private static func editItems() -> [NSMenuItem] {
        func item(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        return [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste), "v"),
            item("Select All", #selector(NSText.selectAll), "a"),
        ]
    }

    @objc private func performMenuItem(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let id = CommandID(rawValue: raw) else { return }
        run(id)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let raw = item.representedObject as? String, let id = CommandID(rawValue: raw) else { return true }
        let availability = self[id].availability()
        if case .disabled(let reason) = availability { item.toolTip = reason } else { item.toolTip = nil }
        return availability == .enabled && !isBlocked(id)
    }
}
