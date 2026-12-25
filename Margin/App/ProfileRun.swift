#if DEBUG || MARGIN_PROFILE
import AppKit
import MarginCore
import QuartzCore

/// Measures the running app against the performance budgets and prints one line per value.
@MainActor
final class ProfileRun: NSObject {
    private let workspace: WorkspaceController
    private let controller: PanelController
    private var onFrame: (() -> Void)?

    init(workspace: WorkspaceController, controller: PanelController) {
        self.workspace = workspace
        self.controller = controller
    }

    func run() async throws {
        let paragraph = "A synthetic sentence with **bold**, `code` and [[Note 1]] to style. "
        let extra = Dictionary(uniqueKeysWithValues: (1...5).map {
            ("Profile/Open \($0).md", String(repeating: paragraph + "\n\n", count: 10_240 / (paragraph.count + 2)))
        })
        let root = try await DemoRun.makeVault("Profile", notes: 10_000, extra: extra)
        let started = CACurrentMediaTime()
        try await workspace.attach(root)
        while workspace.vault?.isIndexed != true { try await Task.sleep(for: .milliseconds(1)) }
        report("index 10,000 notes", milliseconds: CACurrentMediaTime() - started)

        await workspace.openAndWait(VaultPath("Profile/Open 1.md")!)
        await summon(100, label: "one tab")
        measureSearch()
        try await type(200)
        report("footprint while editing", footprint())
        try await checkSave(in: root)

        controller.hide()
        try await Task.sleep(for: .seconds(5))
        report("footprint hidden", footprint())
        let cpu = processorTime()
        try await Task.sleep(for: .seconds(60))
        print(String(format: "idle CPU over 60 s hidden: %.4f %%", (processorTime() - cpu) / 60 * 100))
        report("footprint hidden after 60 s", footprint())

        for number in 2...5 { await workspace.openAndWait(VaultPath("Profile/Open \(number).md")!) }
        await summon(20, label: "five tabs")
        for round in 1...4 {
            await summon(50, label: "five tabs, cycles \(round * 50 - 49)-\(round * 50)")
            report("footprint after \(round * 50) cycles", footprint())
        }
        DemoRun.finish(0)
    }

    // MARK: Latency

    /// Times the shortcut handler until the display link fires for the first frame that contains the panel.
    private func summon(_ count: Int, label: String) async {
        var frames: [Double] = []
        var focus: [Double] = []
        var handler: [Double] = []
        for _ in 0..<count {
            if controller.isVisible { controller.toggle() }
            try? await Task.sleep(for: .milliseconds(20))
            let started = CACurrentMediaTime()
            controller.toggle()
            handler.append(CACurrentMediaTime() - started)
            await nextFrame()
            frames.append(CACurrentMediaTime() - started)
            while !hasFocus, CACurrentMediaTime() - started < 0.2 { try? await Task.sleep(for: .milliseconds(1)) }
            if hasFocus { focus.append(CACurrentMediaTime() - started) }
        }
        report("summon to frame, \(label)", samples: frames)
        report("summon handler, \(label)", samples: handler)
        if focus.isEmpty { print("summon to focus, \(label): never within 200 ms") } else { report("summon to focus, \(label)", samples: focus) }
    }

    private var hasFocus: Bool {
        controller.panel.isKeyWindow && controller.panel.firstResponder === workspace.active?.editor?.textView
    }

    private func nextFrame() async {
        await withCheckedContinuation { continuation in
            onFrame = { continuation.resume() }
            controller.panel.displayIfNeeded()
            CATransaction.flush()
            let link = controller.panel.contentView!.displayLink(target: self, selector: #selector(didPresent))
            link.add(to: .main, forMode: .common)
        }
    }

    @objc private func didPresent(_ link: CADisplayLink) {
        link.invalidate()
        onFrame?()
        onFrame = nil
    }

    private func measureSearch() {
        let queries = ["index", "note 9", "café", "istanbul", "sr 10", "çal", "readme 12", "zzz", "o", "set 3 idea"]
        var times: [Double] = []
        for number in 0..<100 {
            let started = CACurrentMediaTime()
            autoreleasepool { _ = workspace.vault!.search.matches(for: queries[number % queries.count], recent: workspace.recent) }
            times.append(CACurrentMediaTime() - started)
        }
        report("search 10,000 paths", samples: times)
    }

    /// Confirms that the save protocol works inside the sandbox, not only in tests.
    private func checkSave(in root: VaultRoot) async throws {
        let isSaved = await workspace.flushAll()
        let file = root.url(for: VaultPath("Profile/Open 1.md")!)
        let matches = try Data(contentsOf: file) == Data((workspace.active?.editor?.text ?? "").utf8)
        let isQuarantined = getxattr(file.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0
        print("sandboxed \(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] ?? "no"): saved \(isSaved), disk matches \(matches), quarantine flag added \(isQuarantined)")
    }

    private func type(_ count: Int) async throws {
        guard let text = workspace.active?.editor?.textView else { return }
        var times: [Double] = []
        for _ in 0..<count {
            let started = CACurrentMediaTime()
            text.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
            controller.panel.displayIfNeeded()
            times.append(CACurrentMediaTime() - started)
            try await Task.sleep(for: .milliseconds(15))
        }
        report("keystroke", samples: times)
    }

    // MARK: Process counters

    private func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                _ = task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return Double(info.phys_footprint) / 1_048_576
    }

    private func processorTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    private func report(_ label: String, _ mebibytes: Double) { print(String(format: "%@: %.1f MiB", label, mebibytes)) }
    private func report(_ label: String, milliseconds seconds: Double) { print(String(format: "%@: %.1f ms", label, seconds * 1_000)) }

    private func report(_ label: String, samples: [Double]) {
        let sorted = samples.sorted()
        let p95 = sorted[Int((Double(sorted.count) * 0.95).rounded(.up)) - 1]
        print(String(
            format: "%@: median %.2f ms, p95 %.2f ms, max %.2f ms, n %d",
            label, sorted[sorted.count / 2] * 1_000, p95 * 1_000, sorted.last! * 1_000, sorted.count
        ))
    }
}

/// Shows and hides the panel over whichever app is in front and prints who has focus at each step.
@MainActor
struct FocusRun {
    let workspace: WorkspaceController
    let controller: PanelController

    func run() async throws {
        try await workspace.attach(DemoRun.makeVault("Focus", notes: 20, extra: ["Focus.md": "Focus test.\n"]))
        await workspace.openAndWait(VaultPath("Focus.md")!)
        print("bring the app to test to the front, the cycles start in 5 seconds")
        try await Task.sleep(for: .seconds(5))
        let front = frontApp
        print("shortcut \(workspace.hotKey.current?.label ?? "none"), problem: \(workspace.hotKey.failure?.message ?? "none")")
        print("in front: \(front)")
        var failures = 0
        for cycle in 1...20 {
            let started = CACurrentMediaTime()
            controller.toggle()
            try await Task.sleep(for: .milliseconds(250))
            let panel = controller.panel
            let shown = panel.isVisible && panel.isOnActiveSpace && panel.occlusionState.contains(.visible)
            let typing = panel.isKeyWindow && panel.firstResponder === workspace.active?.editor?.textView
            let frontWhileShown = frontApp
            let isActive = NSApp.isActive
            controller.toggle()
            try await Task.sleep(for: .milliseconds(250))
            let hidden = !panel.isVisible && NSApp.keyWindow == nil
            let kept = frontWhileShown == front && frontApp == front
            // The panel only counts as tested when nobody used the Mac in the meantime.
            let input = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
            if input < CACurrentMediaTime() - started {
                print("cycle \(cycle): stopped, the Mac was used during the test")
                DemoRun.finish(2)
            }
            if !(shown && typing && kept && hidden) { failures += 1 }
            print("cycle \(cycle): on this Space \(shown), has the keyboard \(typing), app in front kept \(kept), hidden \(hidden), AppKit active \(isActive)")
        }
        print("failed cycles: \(failures)")
        DemoRun.finish(failures == 0 ? 0 : 1)
    }

    private var frontApp: String {
        guard let app = NSWorkspace.shared.frontmostApplication else { return "none" }
        return "\(app.bundleIdentifier ?? "unknown") \(app.processIdentifier)"
    }
}
#endif
