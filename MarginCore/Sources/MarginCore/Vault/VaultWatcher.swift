import CoreServices
import Foundation

/// Reports changes below the vault root that other programs make, whether or not they use file coordination.
public final class VaultWatcher: @unchecked Sendable {
    public struct Change: Sendable {
        /// Paths the system named. Empty when `needsFullCheck` is set, because the system dropped details.
        public let paths: [VaultPath]
        public let affectsListing: Bool
        public let needsFullCheck: Bool
    }

    private let root: VaultRoot
    private let onChange: @Sendable (Change) -> Void
    private let queue = DispatchQueue(label: "local.margin.watcher", qos: .utility)
    private var stream: FSEventStreamRef?

    public init?(root: VaultRoot, latency: TimeInterval = 0.2, onChange: @escaping @Sendable (Change) -> Void) {
        self.root = root
        self.onChange = onChange
        queue.setSpecific(key: Self.queueKey, value: true)

        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagIgnoreSelf
        stream = FSEventStreamCreate(
            nil,
            { _, info, _, paths, flags, _ in
                guard let info else { return }
                let watcher = Unmanaged<VaultWatcher>.fromOpaque(info).takeUnretainedValue()
                let list = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
                watcher.handle(list, flags: Array(UnsafeBufferPointer(start: flags, count: list.count)))
            },
            &context,
            [root.url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            FSEventStreamCreateFlags(flags)
        )
        guard let stream else { return nil }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    deinit { stop() }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        // Callbacks hold an unretained pointer, so wait until none is running.
        if DispatchQueue.getSpecific(key: Self.queueKey) == nil { queue.sync {} }
    }

    private static let queueKey = DispatchSpecificKey<Bool>()

    private func handle(_ paths: [String], flags: [FSEventStreamEventFlags]) {
        let lost = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
            | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged
            | kFSEventStreamEventFlagUnmount | kFSEventStreamEventFlagMount
        let membership = kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved
            | kFSEventStreamEventFlagItemRenamed
        let all = flags.reduce(0) { $0 | Int($1) }

        if all & lost != 0 {
            onChange(Change(paths: [], affectsListing: true, needsFullCheck: true))
            return
        }
        let visible = paths
            .compactMap { root.path(for: URL(fileURLWithPath: $0)) }
            .filter { path in !path.components.contains { $0.hasPrefix(".") } }
        guard !visible.isEmpty else { return }
        onChange(Change(paths: visible, affectsListing: all & membership != 0, needsFullCheck: false))
    }
}
