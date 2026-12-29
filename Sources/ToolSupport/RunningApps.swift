package import AppKit

/// A running copy of an app, as `NSRunningApplication` describes one. Tests use a pretend one.
@MainActor package protocol RunningApp: AnyObject, Sendable {
    var processIdentifier: pid_t { get }
    var bundleIdentifier: String? { get }
    var isFinishedLaunching: Bool { get }
    var isTerminated: Bool { get }
    @discardableResult func terminate() -> Bool
    @discardableResult func forceTerminate() -> Bool
}

extension NSRunningApplication: RunningApp {}

/// How an app that was asked to quit ended.
package enum Ending: Sendable {
    /// Within 10 seconds of being asked.
    case whenAsked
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
/// It takes as long when the caller has been cancelled, so an interrupted tool doesn't leave the app running.
@MainActor package func quit(_ app: some RunningApp, clock: some Clock<Duration>) async -> Ending {
    // A task of its own isn't cancelled with the caller.
    await Task { () -> Ending in
        app.terminate()
        let asked = await watch(app, for: .seconds(10), clock: clock)
        // However late it was seen, an app that has ended isn't forced to.
        if asked.ended { return asked.inTime ? .whenAsked : .late }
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
