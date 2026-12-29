import CoreGraphics
import Foundation
import ToolSupport

/// The message for a launch check that stopped with this error.
package func explain(_ error: any Error) -> String {
    error is CancellationError ? "The launch check was interrupted." : "\(error)"
}

/// Launches a built app fresh, checks that it finishes launching and that its windows follow a rule, and asks it to
/// quit.
///
/// The bundle must have the expected identifier before it is launched, and the process macOS starts must have it too,
/// so another app can't answer for this one. Other copies of the app may be running. The check looks only at the copy
/// it launched, and never quits a copy it didn't start.
package struct LaunchCheck<Mac: Desktop, Time: Clock<Duration>> {
    /// How long the app may take to finish launching, and to open a window that is required.
    static var launchLimit: Duration { .seconds(15) }
    /// How long to watch for a window that mustn't open. Nothing reports a window that doesn't open, but what a launch
    /// shows is decided as the app finishes launching, so a window it shows is there by then or moments later.
    static var watch: Duration { .seconds(3) }

    private let options: Options
    private let desktop: Mac
    private let clock: Time

    package init(_ options: Options, desktop: Mac, clock: Time) {
        self.options = options
        self.desktop = desktop
        self.clock = clock
    }

    /// Returns what the check saw, or throws what was wrong. Either way, and when it is cancelled, it has quit the copy
    /// it launched, or the error says that this copy may still be running.
    @MainActor package func run() async throws -> String {
        let path = options.app.path, identifier = options.identifier
        // Before anything else, and by the path alone, so that nothing in there is opened and the tests and the control
        // can ask about an app that isn't there.
        if try isInApplications(options.app) {
            throw Failure("\(path) is in the Applications folder. Launching an app from there can replace its system "
                          + "extension, which ends every connection of a VPN. Check a copy in another folder.")
        }
        guard let found = Bundle(url: options.app)?.bundleIdentifier else {
            throw Failure("\(path) has no bundle identifier.")
        }
        guard found == identifier else { throw Failure("\(path) is \(found), not \(identifier).") }
        let alreadyRunning = try desktop.processes()
        let app: Mac.App
        do { app = try await desktop.launch(options.app, arguments: arguments) } catch {
            throw Failure("Could not launch \(path): \(error.localizedDescription)")
        }
        // From here on the check quits this process, so it must be one that the launch started.
        guard !alreadyRunning.contains(app.processIdentifier) else {
            throw Failure("Launching \(path) reached process \(app.processIdentifier), which was already running, so "
                          + "the check left it alone. Quit that copy first.")
        }
        let seen: String
        do { seen = try await inspect(app) } catch { throw await end(app, after: error) }
        let late = "\(identifier) didn't end within 10 seconds of a quit request"
        switch await quit(app, clock: clock) {
        case .whenAsked:
            // NSRunningApplication gives no exit status, so this is all the quit shows.
            return "\(identifier) (process \(app.processIdentifier)) \(seen), and ended within 10 seconds of a quit "
                + "request. The check can't see its exit status."
        case .late:
            throw Failure("\(identifier) wasn't seen to end within 10 seconds of a quit request. The check first saw "
                          + "that it had ended after that.")
        case .whenForced: throw Failure("\(late), so it was forced to.")
        case .unconfirmed: throw Failure("\(late). \(mayStillRun(app))")
        }
    }

    /// What a copy that the check starts is told. Everything else about the app is as it always is. Both openings give
    /// it, because opening the app again can start a new copy too, instead of reaching the launched one.
    private var arguments: [String] {
        // It writes its window state to a temporary folder and leaves the person's saved session as it was.
        var arguments = ["-ApplePersistenceIgnoreState", "YES"]
        // An app that updates itself with Sparkle asks the person, at its second launch, whether to check for updates.
        // This keeps Sparkle from asking and from checking. The app itself shows whether it needs it, so nobody has to
        // remember an option.
        let sparkle = options.app.appending(path: "Contents/Frameworks/Sparkle.framework")
        if Bundle(url: options.app)?.object(forInfoDictionaryKey: "SUFeedURL") != nil
            || FileManager.default.fileExists(atPath: sparkle.path) {
            arguments += ["-SUEnableAutomaticChecks", "NO"]
        }
        return arguments
    }

    /// Ends a copy that the check started, once `problem` has stopped the check. Returns what to throw: the problem
    /// and, if nothing showed that the copy ended, that it may still be running.
    @MainActor private func end(_ app: Mac.App, after problem: any Error) async -> any Error {
        guard await quit(app, clock: clock) == .unconfirmed else { return problem }
        return Failure("\(explain(problem)) \(mayStillRun(app))")
    }

    @MainActor private func mayStillRun(_ app: Mac.App) -> String {
        "Process \(app.processIdentifier), which the check started, didn't end within 5 seconds of being forced to, so "
            + "it may still be running."
    }

    /// Checks the launched copy, and returns what it did as the end of a sentence about it.
    @MainActor private func inspect(_ app: Mac.App) async throws -> String {
        let identifier = options.identifier
        guard app.bundleIdentifier == identifier else {
            throw Failure("The launched process is \(app.bundleIdentifier ?? "an app without an identifier"), "
                          + "not \(identifier).")
        }
        let deadline = clock.now.advanced(by: Self.launchLimit)
        let finished = try await finishesLaunching(app, by: deadline)
        guard !app.isTerminated else { throw Failure("\(identifier) ended during its launch.") }
        guard finished else { throw Failure("\(identifier) didn't finish launching within 15 seconds.") }

        switch options.rule {
        case .required(let minimum):
            let last = try await look(for: minimum, in: app, until: deadline)
            guard let window = last.window else {
                throw Failure(app.isTerminated ? "\(identifier) ended before it opened its window."
                    : "\(identifier) opened no window of at least \(minimum.words) within 15 seconds. Its windows: "
                        + (last.all.isEmpty ? "none." : last.all.map(\.description).joined(separator: ", ") + "."))
            }
            guard last.inTime else {
                throw Failure("\(identifier) wasn't seen to open its window within 15 seconds. The check first saw a "
                              + "\(window) after that.")
            }
            guard !app.isTerminated else { throw Failure("\(identifier) ended after it opened its window.") }
            return "opened a \(window)"
        case .forbidden(let minimum):
            try await expectNoWindow(minimum, in: app, "at its launch")
            try await reopen(app)
            try await expectNoWindow(minimum, in: app, "when it was opened again")
            return "opened no window of \(minimum.words) or more in the 3 seconds after its launch or in the 3 seconds "
                + "after it was opened again"
        }
    }

    /// Waits until the app has finished launching, it ends or the time is up. Returns whether the check saw it finish
    /// in time: a sleep can last longer than it was asked to, and what is first seen after the deadline doesn't count.
    @MainActor private func finishesLaunching(_ app: Mac.App, by deadline: Time.Instant) async throws -> Bool {
        while !app.isTerminated {
            let finished = app.isFinishedLaunching, now = clock.now
            if finished || now >= deadline { return finished && now <= deadline }
            try await sleep(.milliseconds(100), orUntil: deadline)
        }
        return false
    }

    @MainActor private func expectNoWindow(_ minimum: CGSize, in app: Mac.App, _ moment: String) async throws {
        // A window counts here even when the last look came late: it shouldn't be there then either.
        let last = try await look(for: minimum, in: app, until: clock.now.advanced(by: Self.watch))
        if let window = last.window {
            throw Failure("\(options.identifier) showed a \(window) \(moment), and should show none.")
        }
        if app.isTerminated { throw Failure("\(options.identifier) ended \(moment).") }
    }

    /// What the last look at an app's windows showed.
    private struct Look {
        /// A window as big as it was looking for.
        let window: Window?
        let all: [Window]
        /// Whether the look was over by the deadline.
        let inTime: Bool
    }

    /// Looks for a window at least this big, at once and then again until there is one, the app ends or the time is up.
    /// The last look is never before the deadline unless one of the other two stopped it.
    @MainActor private func look(for minimum: CGSize, in app: Mac.App, until deadline: Time.Instant) async throws
        -> Look {
        while true {
            guard let windows = desktop.windows(of: app.processIdentifier) else {
                throw Failure("The check got no window list, so it couldn't look for \(options.identifier)'s windows. "
                              + "That isn't a pass: it looked at nothing. macOS gives no window list outside a desktop "
                              + "session.")
            }
            let now = clock.now
            let window = windows.first { $0.isAtLeast(minimum) }
            if window != nil || app.isTerminated || now >= deadline {
                return Look(window: window, all: windows, inTime: now <= deadline)
            }
            try await sleep(.milliseconds(250), orUntil: deadline)
        }
    }

    /// Sleeps this long, but not past the deadline.
    @MainActor private func sleep(_ duration: Duration, orUntil deadline: Time.Instant) async throws {
        try await clock.sleep(until: min(clock.now.advanced(by: duration), deadline), tolerance: nil)
    }

    /// Opens the running copy again. The opening must reach that copy.
    @MainActor private func reopen(_ app: Mac.App) async throws {
        let path = options.app.path
        let alreadyRunning = try desktop.processes()
        let reopened: Mac.App
        do { reopened = try await desktop.reopen(options.app, arguments: arguments) } catch {
            throw Failure("Could not open \(path) again: \(error.localizedDescription)")
        }
        guard reopened.processIdentifier != app.processIdentifier else { return }
        let problem = Failure("Opening \(path) again reached process \(reopened.processIdentifier), not process "
                              + "\(app.processIdentifier), which this check launched.")
        // A copy this opening started is the check's to end. One that was already running isn't.
        guard !alreadyRunning.contains(reopened.processIdentifier) else { throw problem }
        throw await end(reopened, after: problem)
    }
}
