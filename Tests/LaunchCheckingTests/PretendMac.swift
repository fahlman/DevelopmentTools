import CoreGraphics
import Foundation
import LaunchChecking
import Synchronization
import ToolSupport

/// A clock on which time passes only when something sleeps, and then at once.
final class PretendClock: Clock {
    struct Instant: InstantProtocol {
        var time: Swift.Duration
        func advanced(by duration: Swift.Duration) -> Instant { Instant(time: time + duration) }
        func duration(to other: Instant) -> Swift.Duration { other.time - time }
        static func < (left: Instant, right: Instant) -> Bool { left.time < right.time }
    }

    /// How much longer than asked each sleep lasts, as a real one can.
    private let oversleeps: Swift.Duration
    private let time = Mutex(Swift.Duration.zero)
    var now: Instant { Instant(time: time.withLock { $0 }) }
    var minimumResolution: Swift.Duration { .zero }

    init(oversleeps: Swift.Duration = .zero) { self.oversleeps = oversleeps }

    func sleep(until deadline: Instant, tolerance: Swift.Duration?) async throws {
        try Task.checkCancellation()
        time.withLock { $0 = max($0, deadline.time + oversleeps) }
    }
}

/// A copy of a pretend app. Its times are on the clock, where the launch is at zero.
@MainActor final class PretendApp: RunningApp {
    let clock: PretendClock
    /// Which copy this object stands for. Two objects can stand for the same one, whatever numbers they give.
    private nonisolated let copy: UUID
    let processIdentifier: pid_t
    var bundleIdentifier: String? = "an.app"
    var finishesLaunching = Duration.milliseconds(300)
    /// When it ends by itself.
    var ends: Duration?
    var quitsWhenAsked = true, endsWhenForced = true
    /// How long after it was asked it ends.
    var takesToQuit = Duration.zero
    /// Whether a quit request is delivered to it.
    var getsRequest = true
    /// How long after a request that isn't delivered it ends by itself, or nil for never.
    var endsUnasked: Duration?
    var windows: [(opens: Duration, window: Window)] = []
    /// When a request was delivered to it.
    private var asked: Duration?
    /// What the check has tried, whether or not that reached it.
    private(set) var wasAsked = false, wasForced = false

    init(_ clock: PretendClock, process: pid_t = 100, sameCopyAs other: PretendApp? = nil) {
        self.clock = clock
        processIdentifier = process
        copy = other?.copy ?? UUID()
    }

    nonisolated static func == (left: PretendApp, right: PretendApp) -> Bool { left.copy == right.copy }

    var isFinishedLaunching: Bool { clock.now.time >= finishesLaunching }
    var isTerminated: Bool {
        let now = clock.now.time
        if wasForced && endsWhenForced { return true }
        if let asked, quitsWhenAsked, now >= asked + takesToQuit { return true }
        return ends.map { now >= $0 } ?? false
    }
    func terminate() -> Bool {
        wasAsked = true
        let now = clock.now.time
        if getsRequest {
            asked = asked ?? now
        } else if let endsUnasked {
            ends = now + endsUnasked
        }
        return getsRequest
    }
    func forceTerminate() -> Bool { wasForced = true; return true }
}

/// What can be wrong with the list of running processes that macOS gives.
enum BadList: CaseIterable {
    /// Reading it failed.
    case failed
    /// It fills all the room there was for it, so it may have been cut short.
    case full
}

/// A Mac with one pretend app, which shows a window from `onReopening` when it is opened again.
@MainActor final class PretendMac: Desktop {
    let clock: PretendClock
    let app: PretendApp
    var listsWindows = true
    var launchError: Failure?
    var onReopening: Window?
    /// The copy that answers when the app is opened again, if not the one that was launched.
    var otherCopy: PretendApp?
    var alreadyRunning: Set<pid_t> = []
    /// Which reading of the process list goes wrong, and how. The first comes before the launch, and the second before
    /// the app is opened again.
    var badList: (reading: Int, problem: BadList)?
    /// When the display falls asleep, if it does.
    var displaySleeps: Duration?
    /// Interrupts the check, as Control-C does, once it has launched the app.
    var interruptsCheck = false
    private(set) var launches = 0, openings = 0
    /// What each opening gave a copy that it would start: the launch, and then opening the app again.
    private(set) var arguments: [[String]] = []
    private var readings = 0
    /// Whether a launch has started the app. One that macOS refused hasn't.
    private var isRunning = false

    /// `process` is the number that macOS gives for the launched app.
    init(oversleeps: Duration = .zero, process: pid_t = 100) {
        clock = PretendClock(oversleeps: oversleeps)
        app = PretendApp(clock, process: process)
    }

    func launch(_ url: URL, arguments: [String]) async throws -> PretendApp {
        launches += 1
        self.arguments.append(arguments)
        if let launchError { throw launchError }
        isRunning = true
        if interruptsCheck { unsafe withUnsafeCurrentTask { unsafe $0?.cancel() } }
        return app
    }

    func reopen(_ url: URL, arguments: [String]) async throws -> PretendApp {
        openings += 1
        self.arguments.append(arguments)
        if let onReopening { app.windows.append((clock.now.time + .seconds(1), onReopening)) }
        return otherCopy ?? app
    }

    func processes() throws -> Set<pid_t> {
        readings += 1
        // Something else always runs too, and a list that is as it should be leaves room.
        var room: [pid_t] = [1] + alreadyRunning
        if isRunning, let process = app.process { room.append(process) }
        var count = room.count
        room += [0, 0]
        if let badList, badList.reading == readings { count = badList.problem == .failed ? 0 : room.count }
        return try completeList(in: room, count: Int32(count))
    }

    func windows(of process: pid_t) -> [Window]? {
        guard listsWindows else { return nil }
        guard process == app.processIdentifier else { return [] }
        return app.windows.filter { $0.opens <= clock.now.time }.map(\.window)
    }

    var isDisplayAsleep: Bool { displaySleeps.map { $0 <= clock.now.time } ?? false }

    /// Runs the launch check on an app bundle with this identifier, or with none. `information` goes into its
    /// Info.plist too, and `framework` is one that it carries.
    func check(_ rule: WindowRule, bundle identifier: String? = "an.app", information: [String: String] = [:],
               framework: String? = nil) async throws -> String {
        try await withTemporaryFolder("launch-checking-tests") { folder in
            let contents = folder.appending(path: "Example.app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            if let framework {
                try FileManager.default.createDirectory(at: contents.appending(path: "Frameworks/\(framework)"),
                                                        withIntermediateDirectories: true)
            }
            var info = information
            info["CFBundleExecutable"] = "Example"
            info["CFBundlePackageType"] = "APPL"
            info["CFBundleIdentifier"] = identifier
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appending(path: "Info.plist"))
            return try await check(rule, at: folder.appending(path: "Example.app"))
        }
    }

    /// Runs the launch check on the app at this place, if there is one.
    func check(_ rule: WindowRule, at app: URL) async throws -> String {
        let options = Options(app: app, identifier: "an.app", rule: rule)
        return try await LaunchCheck(options, desktop: self, clock: clock).run()
    }

    /// The message the check fails with, or nil when it passes.
    func failure(_ rule: WindowRule, bundle identifier: String? = "an.app") async throws -> String? {
        do {
            _ = try await check(rule, bundle: identifier)
            return nil
        } catch let failure as Failure { return failure.description }
    }
}
