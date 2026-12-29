package import AppKit

/// A running copy of an app, as `NSRunningApplication` describes one. Tests use a pretend one.
///
/// Two of them are equal when they stand for the same copy. For `NSRunningApplication` that is its `isEqual`, which
/// Apple says to use instead of the process number: two objects can stand for one copy, and an app may have no number.
@MainActor package protocol RunningApp: AnyObject, Equatable, Sendable {
    /// Its number, or -1 when macOS has none for it. Use `process`, which can't be taken for a number then.
    var processIdentifier: pid_t { get }
    var bundleIdentifier: String? { get }
    var isFinishedLaunching: Bool { get }
    var isTerminated: Bool { get }
    /// Asks it to quit, and returns whether the request was delivered.
    func terminate() -> Bool
    @discardableResult func forceTerminate() -> Bool
}

extension NSRunningApplication: RunningApp {}

extension RunningApp {
    /// Its process number, or nil when macOS gives none.
    package var process: pid_t? { processIdentifier > 0 ? processIdentifier : nil }
}

/// How an app that was asked to quit ended.
package enum Ending: Sendable {
    /// Within 10 seconds of a request that was delivered to it.
    case whenAsked
    /// Without being forced to, but the request wasn't delivered, so it may have ended by itself.
    case unasked
    /// Without being forced to, but that was first seen after the 10 seconds.
    case late
    /// Only once it was forced to.
    case whenForced
    /// Not within 5 seconds of being forced to either, so it may still be running.
    case unconfirmed
}

/// Asks an app to quit and waits up to 10 seconds for its process to end. If it hasn't, forces it to and waits up to 5
/// more. Returns what it saw, and never says that an app ended without having seen it.
///
/// It takes as long when the request wasn't delivered, because the app may be ending just then, and when the caller has
/// been cancelled, so an interrupted tool doesn't leave the app running.
@MainActor package func quit(_ app: some RunningApp, clock: some Clock<Duration>) async -> Ending {
    // A task of its own isn't cancelled with the caller.
    await Task { () -> Ending in
        let isDelivered = app.terminate()
        let asked = await watch(app, for: .seconds(10), clock: clock)
        // However late it was seen, an app that has ended isn't forced to.
        if asked.ended {
            guard isDelivered else { return .unasked }
            return asked.inTime ? .whenAsked : .late
        }
        app.forceTerminate()
        return await watch(app, for: .seconds(5), clock: clock).ended ? .whenForced : .unconfirmed
    }.value
}

/// Waits until the app has ended or the time is up. Returns whether it had ended at the last look, and whether that
/// look was over by the deadline: a sleep can last longer than it was asked to.
@MainActor private func watch(_ app: some RunningApp, for limit: Duration,
                              clock: some Clock<Duration>) async -> (ended: Bool, inTime: Bool) {
    let deadline = clock.now.advanced(by: limit)
    while true {
        let ended = app.isTerminated, now = clock.now
        if ended || now >= deadline { return (ended, now <= deadline) }
        try? await clock.sleep(until: min(now.advanced(by: .milliseconds(100)), deadline), tolerance: nil)
    }
}
