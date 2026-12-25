import AppKit
import MarginCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences: Preferences
    private let supportFolder: URL?
    /// Replaces opening the last vault, for runs on synthetic notes.
    private let start: (@MainActor (WorkspaceController, PanelController) async -> Void)?
    private var workspace: WorkspaceController!
    private var panelController: PanelController!
    private var statusItem: NSStatusItem!

    init(
        preferences: Preferences = Preferences(), supportFolder: URL? = nil,
        start: (@MainActor (WorkspaceController, PanelController) async -> Void)? = nil
    ) {
        self.preferences = preferences
        self.supportFolder = supportFolder
        self.start = start
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let recovery: RecoveryStore
        do {
            let support = try supportFolder ?? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            recovery = try RecoveryStore(folder: support.appending(path: "Margin/Recovery", directoryHint: .isDirectory))
        } catch {
            // Without a place for drafts Margin can't keep its promise not to lose text.
            let alert = NSAlert()
            alert.messageText = "Margin can't create its recovery folder"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            exit(1)
        }

        let hotKey = HotKeyService(registrar: CarbonHotKeyRegistrar()) { [weak self] in self?.panelController.toggle() }
        if let saved = preferences.hotKey { try? hotKey.bind(saved) }
        workspace = WorkspaceController(preferences: preferences, recovery: recovery, hotKey: hotKey)
        panelController = PanelController(content: workspace.view, preferences: preferences) { [weak self] in
            self?.workspace.focusTarget
        }
        workspace.panelController = panelController
        panelController.onHide = { [weak self] in self?.workspace.flushAfterHiding() }
        panelController.onShow = { [weak self] in self?.workspace.reconcileAll() }
        panelController.onFocusLost = { [weak self] in self?.workspace.flushActive() }

        NSApp.mainMenu = workspace.commands.mainMenu()
        makeStatusItem()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )

        let isFirstLaunch = preferences.vaultBookmark == nil
        Task {
            if let start { return await start(workspace, panelController) }
            await workspace.restoreVault()
            if isFirstLaunch { panelController.show() }
        }
    }

    @objc private func didWake() { workspace.reconcileAll() }

    // MARK: Menu bar

    private func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Margin")
        let menu = NSMenu()
        let toggle = NSMenuItem(title: "Show or Hide Margin", action: #selector(togglePanel), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        for id in [CommandID.quickSwitcher, .newNote, .dailyNote, .settings, .recoverDrafts] {
            let item = NSMenuItem(title: workspace.commands[id].title, action: #selector(runFromMenuBar), keyEquivalent: "")
            item.target = self
            item.representedObject = id.rawValue
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(workspace.commands.menuItem(.quit))
        statusItem.menu = menu
    }

    @objc private func togglePanel() { panelController.toggle() }

    @objc private func runFromMenuBar(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let id = CommandID(rawValue: raw) else { return }
        panelController.show()
        workspace.commands.run(id)
    }

    // MARK: Lifecycle

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panelController.show()
        return false
    }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        Task {
            let isSafe = await workspace.prepareToQuit()
            if !isSafe { panelController.showWithoutFocus() }
            app.reply(toApplicationShouldTerminate: isSafe)
        }
        return .terminateLater
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
