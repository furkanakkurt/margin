import Foundation

@MainActor
public protocol Scheduler: AnyObject {
    /// Runs `action` once after `delay`, unless the returned closure is called first.
    func after(_ delay: Duration, _ action: @escaping @MainActor () -> Void) -> @MainActor () -> Void
}

public final class TaskScheduler: Scheduler {
    public init() {}

    public func after(_ delay: Duration, _ action: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let task = Task { @MainActor in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { action() }
        }
        return { task.cancel() }
    }
}
