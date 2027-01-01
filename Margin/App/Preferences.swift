import Foundation
import MarginCore

enum Theme: String, Codable, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"
}

/// What to restore for one vault. Holds paths and positions, never note text.
struct WorkspaceState: Codable, Equatable {
    struct Tab: Codable, Equatable {
        var path: VaultPath
        var caret = 0
        var firstVisibleCharacter = 0
    }

    var tabs: [Tab] = []
    var active: VaultPath?
    var recent: [VaultPath] = []
    var expandedFolders: [VaultPath] = []
    var isExplorerPinned = false
    var explorerWidth: Double = 220
}

protocol PreferenceStore: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: PreferenceStore {}

@MainActor
final class Preferences {
    static let fontSizes = 12.0...24.0
    static let opacities = 0.7...1.0

    private let defaults: any PreferenceStore
    var onChange: (() -> Void)?

    init(defaults: any PreferenceStore = UserDefaults.standard) {
        self.defaults = defaults
    }

    private func value<T: Codable>(_ key: String, default fallback: T) -> T {
        guard let data = defaults.data(forKey: key) else { return fallback }
        return (try? JSONDecoder().decode(T.self, from: data)) ?? fallback
    }

    private func store<T: Codable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private func change<T: Codable>(_ value: T, _ key: String) {
        store(value, key)
        onChange?()
    }

    var theme: Theme {
        get { value("theme", default: .system) }
        set { change(newValue, "theme") }
    }
    var fontSize: Double {
        get { value("fontSize", default: 15).clamped(to: Self.fontSizes) }
        set { change(newValue, "fontSize") }
    }
    var opacity: Double {
        get { value("opacity", default: 1).clamped(to: Self.opacities) }
        set { change(newValue, "opacity") }
    }
    var isStylingEnabled: Bool {
        get { value("sourceStyling", default: true) }
        set { change(newValue, "sourceStyling") }
    }
    var isCaptureEnabled: Bool {
        get { value("chromeCapture", default: false) }
        set { change(newValue, "chromeCapture") }
    }

    /// Nil when the user turned the global shortcut off.
    var hotKey: HotKey? {
        get { value("hotKey", default: HotKey.standard) }
        set { store(newValue, "hotKey") }
    }
    var placements: [String: PanelPlacement] {
        get { value("placements", default: [:]) }
        set { store(newValue, "placements") }
    }
    var vaultBookmark: Data? {
        get { defaults.data(forKey: "vaultBookmark") }
        set { defaults.set(newValue, forKey: "vaultBookmark") }
    }

    var newNoteFolder: VaultPath {
        get { value("newNoteFolder", default: .root) }
        set { store(newValue, "newNoteFolder") }
    }
    var noteTemplate: VaultPath? {
        get { value("noteTemplate", default: nil) }
        set { store(newValue, "noteTemplate") }
    }
    /// Nil when pasted images go where Obsidian would put them.
    var imageFolder: VaultPath? {
        get { value("imageFolder", default: nil) }
        set { store(newValue, "imageFolder") }
    }
    var dailyFolder: VaultPath {
        get { value("dailyFolder", default: VaultPath("Daily")!) }
        set { store(newValue, "dailyFolder") }
    }
    var dailyFormat: DailyNote.Format {
        get { value("dailyFormat", default: .dashed) }
        set { store(newValue, "dailyFormat") }
    }
    var dailyTemplate: VaultPath? {
        get { value("dailyTemplate", default: nil) }
        set { store(newValue, "dailyTemplate") }
    }
    var conceptsFolder: VaultPath {
        get { value("conceptsFolder", default: VaultPath("Concepts")!) }
        set { store(newValue, "conceptsFolder") }
    }

    func workspace(for vault: String) -> WorkspaceState {
        value("workspace.\(vault)", default: WorkspaceState())
    }

    func setWorkspace(_ state: WorkspaceState, for vault: String) {
        store(state, "workspace.\(vault)")
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
