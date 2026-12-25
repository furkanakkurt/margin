import AppKit
import MarginCore

/// Access to the user's chosen folder across launches, through a security-scoped bookmark.
@MainActor
final class VaultAccess {
    private let preferences: Preferences
    private var activeURL: URL?

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    /// Reopens the folder from the last session. Returns nil when none was chosen yet.
    func restore() throws(VaultError) -> URL? {
        guard let bookmark = preferences.vaultBookmark else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &isStale
        ) else { throw .vaultUnavailable }
        try start(url)
        if isStale { remember(url) }
        return url
    }

    /// Switches to a folder the user just picked.
    func adopt(_ url: URL) throws(VaultError) {
        try start(url)
        remember(url)
    }

    private func start(_ url: URL) throws(VaultError) {
        let isScoped = url.startAccessingSecurityScopedResource()
        // Outside the sandbox there is no scope to enter, so readability decides.
        guard isScoped || FileManager.default.isReadableFile(atPath: url.path) else { throw .vaultUnavailable }
        activeURL?.stopAccessingSecurityScopedResource()
        activeURL = isScoped ? url : nil
    }

    private func remember(_ url: URL) {
        preferences.vaultBookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}

/// One attached vault: its folder, path index and change notifications.
@MainActor
final class OpenVault {
    let root: VaultRoot
    let images: ImageStore
    private(set) var listing = VaultListing.empty
    private(set) var search = PathSearch(paths: [])
    /// Read with the listing, so a key press never waits for the disk.
    private(set) var indentation = Indentation()
    private(set) var isIndexed = false
    var onListingChange: (() -> Void)?
    /// Paths that other programs touched, or nil when any file may have changed.
    var onFilesChange: ((Set<VaultPath>?) -> Void)?

    private var watcher: VaultWatcher?
    private var scan: Task<Void, Never>?

    init(root: VaultRoot) {
        self.root = root
        images = ImageStore(root: root)
        watcher = VaultWatcher(root: root) { [weak self] change in
            Task { @MainActor in self?.handle(change) }
        }
    }

    private func handle(_ change: VaultWatcher.Change) {
        if change.affectsListing {
            Task {
                await refresh()
                onFilesChange?(change.needsFullCheck ? nil : Set(change.paths))
            }
        } else {
            onFilesChange?(Set(change.paths))
        }
    }

    /// Lists the vault again. A newer call replaces one that is still running.
    func refresh() async {
        scan?.cancel()
        let root = root
        let work = Task.detached(priority: .userInitiated) { () -> (VaultListing, PathSearch, Indentation)? in
            guard let listing = try? root.list(isCancelled: { Task.isCancelled }) else { return nil }
            return (listing, PathSearch(paths: listing.notes.map(\.path)), root.indentation())
        }
        let task = Task {
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, let (listing, search, indentation) = result else { return }
            self.listing = listing
            self.search = search
            self.indentation = indentation
            isIndexed = true
            onListingChange?()
        }
        scan = task
        await task.value
    }

    func detach() {
        scan?.cancel()
        watcher?.stop()
        watcher = nil
        onListingChange = nil
        onFilesChange = nil
        images.onChange = nil
    }
}
