import Foundation

// A Shortcuts action can launch Annotate and reach `perform()` before
// `applicationDidFinishLaunching` runs: the system delivers the action on the main actor while
// launch is still under way, so there's no overlay, status item, or `AppDelegate.shared` yet.
// Actions wait here for launch to finish instead of failing.

extension AppDelegate {
    /// A Shortcuts action waiting for launch to finish.
    private struct LaunchWaiter {
        let continuation: CheckedContinuation<AppDelegate?, Never>
        let deadline: Task<Void, Never>
    }

    /// Actions waiting for launch, in no particular order. Launch resumes them all at once.
    private static var launchWaiters: [UUID: LaunchWaiter] = [:]

    /// How long an action waits for launch before it fails with `appNotReady`. Tests shorten it.
    static var launchWaitLimit: Duration = .seconds(10)

    /// The app delegate once it's ready for actions. When an action launched the app, this
    /// waits up to `launchWaitLimit` for launch to finish, then throws `appNotReady`. A
    /// cancelled action stops waiting and throws `CancellationError`.
    static func launched() async throws -> AppDelegate {
        if let shared, shared.isReadyForActions {
            return shared
        }
        let id = UUID()
        let delegate = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let deadline = Task { @MainActor in
                    try? await Task.sleep(for: launchWaitLimit)
                    endLaunchWait(id, with: nil)
                }
                launchWaiters[id] = LaunchWaiter(continuation: continuation, deadline: deadline)
            }
        } onCancel: {
            Task { @MainActor in endLaunchWait(id, with: nil) }
        }
        try Task.checkCancellation()
        guard let delegate else { throw AnnotateIntentError.appNotReady }
        return delegate
    }

    /// Hands every waiting action `delegate`. Called once launch has finished.
    static func resumeLaunchWaiters(with delegate: AppDelegate) {
        launchWaiters.keys.forEach { endLaunchWait($0, with: delegate) }
    }

    /// Whether any action is waiting for launch. Tests check it.
    static var hasLaunchWaiters: Bool { !launchWaiters.isEmpty }

    private static func endLaunchWait(_ id: UUID, with delegate: AppDelegate?) {
        guard let waiter = launchWaiters.removeValue(forKey: id) else { return }
        waiter.deadline.cancel()
        waiter.continuation.resume(returning: delegate)
    }
}
