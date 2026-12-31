import CoreGraphics
import Foundation
import LaunchChecking
import Testing
import ToolSupport

private let window = WindowRule.required(minimum: CGSize(width: 680, height: 460))
private let noWindow = WindowRule.forbidden(minimum: CGSize(width: 360, height: 64))

private func sized(_ width: Int, _ height: Int, onScreen: Bool = true) -> Window {
    Window(size: CGSize(width: width, height: height), onScreen: onScreen)
}

private let displayAsleep = "The display is asleep. macOS then lists windows smaller than they are, so the check can't "
    + "go by their sizes. Wake the display and keep it awake."
private let noProcessList = "macOS gave no complete list of the running processes, so one of them could be missed."

private func mayStillRun(_ process: Int) -> String {
    "Process \(process), which the check started, didn't end within 5 seconds of being forced to, so it may still be "
        + "running."
}

/// The end of the message when opening the app again reached another copy, with this number or none.
private func reachedAnother(_ process: pid_t?) -> String {
    " again reached another copy (\(process.map { "process \($0)" } ?? "no process number")), not the one that this "
        + "check launched (process 100)."
}

private let leftAlone = " Nothing shows that the check started that copy, so it was left alone."

@Suite("Launch check") @MainActor
struct LaunchCheckTests {
    let mac = PretendMac()

    // MARK: An app that must open a window

    @Test("A window of the smallest size passes, on screen or off it, as on a locked Mac", arguments: [true, false])
    func opensWindow(onScreen: Bool) async throws {
        mac.app.windows = [(.seconds(1), sized(100, 40)), (.seconds(2), sized(680, 460, onScreen: onScreen))]
        #expect(try await mac.check(window) == "an.app (process 100) opened a 680 by 460 window "
            + "\(onScreen ? "on screen" : "off screen"), and ended within 10 seconds of a quit request. "
            + "The check can't see its exit status.")
        #expect(mac.app.wasAsked && !mac.app.wasForced && mac.openings == 0)
    }

    @Test("A smaller window doesn't count, in either direction", arguments: [(679, 900), (900, 459)])
    func windowTooSmall(width: Int, height: Int) async throws {
        mac.app.windows = [(.seconds(1), sized(width, height))]
        #expect(try await mac.failure(window) == "an.app opened no window of at least 680 by 460 within 15 seconds. "
            + "Its windows: \(width) by \(height) window on screen.")
        #expect(mac.app.wasAsked)
    }

    @Test("The window has 15 seconds to open, even in an app that takes almost as long to finish launching",
          arguments: [300, 14_900], [14_000, 14_900, 15_000, 15_100, 16_000])
    func windowDeadline(finishes: Int, opens: Int) async throws {
        mac.app.finishesLaunching = .milliseconds(finishes)
        mac.app.windows = [(.milliseconds(opens), sized(800, 600))]
        let failure = try await mac.failure(window)
        #expect(failure == (opens <= 15_000 ? nil : "an.app opened no window of at least 680 by 460 within 15 seconds. "
            + "Its windows: none."))
        #expect(mac.app.wasAsked)
    }

    @Test("A window that is first seen after 15 seconds, because a sleep lasted too long, came too late")
    func windowSeenLate() async throws {
        // The last look before the deadline is at 14.9 seconds, and the one after it at 15.15.
        let mac = PretendMac(oversleeps: .milliseconds(150))
        mac.app.finishesLaunching = .milliseconds(14_500)
        mac.app.windows = [(.milliseconds(15_100), sized(800, 600))]
        #expect(try await mac.failure(window) == "an.app wasn't seen to open its window within 15 seconds. The check "
            + "first saw a 800 by 600 window on screen after that.")
        #expect(mac.app.wasAsked)
    }

    @Test("An app that ends before its window opens fails")
    func endsBeforeWindow() async throws {
        mac.app.ends = .seconds(2)
        #expect(try await mac.failure(window) == "an.app ended before it opened its window.")
    }

    // MARK: An app that must open none

    @Test("No window passes only after watching for 3 seconds, twice, and small panels don't count")
    func opensNoWindow() async throws {
        mac.app.windows = [(.zero, sized(359, 900)), (.zero, sized(900, 63))]
        #expect(try await mac.check(noWindow) == "an.app (process 100) opened no window of 360 by 64 or more in the "
            + "3 seconds after its launch or in the 3 seconds after it was opened again, and ended within 10 seconds "
            + "of a quit request. The check can't see its exit status.")
        #expect(mac.clock.now.time >= .seconds(6) && mac.openings == 1 && mac.app.wasAsked)
    }

    @Test("A window at the launch fails, even one off screen that opens late in the watch")
    func windowAtLaunch() async throws {
        mac.app.windows = [(.seconds(3), sized(360, 64, onScreen: false))]
        #expect(try await mac.failure(noWindow)
            == "an.app showed a 360 by 64 window off screen at its launch, and should show none.")
        #expect(mac.app.wasAsked && mac.openings == 0)
    }

    @Test("A window when the app is opened again fails")
    func windowOnReopening() async throws {
        mac.onReopening = sized(500, 240)
        #expect(try await mac.failure(noWindow)
            == "an.app showed a 500 by 240 window on screen when it was opened again, and should show none.")
        #expect(mac.app.wasAsked)
    }

    @Test("An app that ends while it is watched fails",
          arguments: [(2, "at its launch"), (5, "when it was opened again")])
    func endsWhileWatched(ends: Int, moment: String) async throws {
        mac.app.ends = .seconds(ends)
        #expect(try await mac.failure(noWindow) == "an.app ended \(moment).")
    }

    @Test("Opening the app again must reach the copy that was launched, and only a copy the check started is quit",
          arguments: [true, false])
    func reachesOtherCopy(wasRunning: Bool) async throws {
        let other = PretendApp(mac.clock, process: 200)
        mac.otherCopy = other
        if wasRunning { mac.alreadyRunning = [200] }
        let failure = try #require(try await mac.failure(noWindow))
        #expect(failure.hasSuffix(reachedAnother(200) + (wasRunning ? leftAlone : "")))
        #expect(other.wasAsked == !wasRunning && mac.app.wasAsked)
    }

    @Test("Another copy isn't taken for the launched one or quit when its number is missing or the same",
          arguments: [pid_t(-1), 0, 100])
    func reachesUnprovenCopy(process: pid_t) async throws {
        let other = PretendApp(mac.clock, process: process)
        mac.otherCopy = other
        let failure = try #require(try await mac.failure(noWindow))
        #expect(failure.hasSuffix(reachedAnother(process > 0 ? process : nil) + leftAlone))
        #expect(!other.wasAsked && !other.wasForced)
        // The launched copy is still known to be the check's own.
        #expect(mac.app.wasAsked && !mac.app.wasForced)
    }

    @Test("Another object that stands for the launched copy counts as that copy, whatever number it gives",
          arguments: [pid_t(100), -1])
    func reachesSameCopy(process: pid_t) async throws {
        let same = PretendApp(mac.clock, process: process, sameCopyAs: mac.app)
        mac.otherCopy = same
        let failure = try await mac.failure(noWindow)
        #expect(failure == nil)
        #expect(mac.openings == 1 && mac.app.wasAsked && !same.wasAsked)
    }

    @Test("Without a complete list of what runs, the app isn't opened again, and the other copy stays as it is",
          arguments: BadList.allCases)
    func reopeningWithoutProcessList(problem: BadList) async throws {
        let other = PretendApp(mac.clock, process: 200)
        mac.otherCopy = other
        mac.alreadyRunning = [200]
        mac.badList = (reading: 2, problem: problem)
        #expect(try await mac.failure(noWindow) == noProcessList)
        #expect(mac.launches == 1 && mac.openings == 0)
        #expect(mac.app.wasAsked && !other.wasAsked && !other.wasForced)
    }

    @Test("A copy that opening the app again started, and that doesn't end, is reported with the failure")
    func reopenedCopySurvives() async throws {
        let other = PretendApp(mac.clock, process: 200)
        other.quitsWhenAsked = false
        other.endsWhenForced = false
        mac.otherCopy = other
        let failure = try #require(try await mac.failure(noWindow))
        #expect(failure.hasSuffix(reachedAnother(200) + " " + mayStillRun(200)))
        #expect(other.wasForced && mac.app.wasAsked && !mac.app.wasForced)
    }

    @Test("Another copy that the reopening reaches fails, and one that it started had the launched copy's protection",
          arguments: ["Sparkle.framework", "Another.framework"], [true, false])
    func replacementCopy(framework: String, wasRunning: Bool) async throws {
        let other = PretendApp(mac.clock, process: 200)
        mac.otherCopy = other
        if wasRunning { mac.alreadyRunning = [200] }
        let failure = await #expect(throws: Failure.self) { try await mac.check(noWindow, framework: framework) }
        #expect(failure?.description.hasSuffix(reachedAnother(200) + (wasRunning ? leftAlone : "")) == true)
        let expected = ["-ApplePersistenceIgnoreState", "YES"]
            + (framework == "Sparkle.framework" ? ["-SUEnableAutomaticChecks", "NO"] : [])
        #expect(mac.arguments == [expected, expected])
        #expect(mac.app.wasAsked && other.wasAsked == !wasRunning && !other.wasForced)
    }

    // MARK: Any app

    @Test("A window size that no whole number can hold is reported, and the app is still quit")
    func endlessWindow() async throws {
        mac.app.windows = [(.zero, Window(size: CGSize(width: Double.infinity, height: 460), onScreen: true))]
        #expect(try await mac.failure(noWindow)
            == "an.app showed a inf by 460 window on screen at its launch, and should show none.")
        #expect(mac.app.wasAsked)
    }

    @Test("An app in the Applications folder is refused by its place alone, whatever path leads there",
          arguments: ["/Applications", "/Applications/Utilities", "/System/Volumes/Data/Applications"])
    func inApplications(folder: String) async throws {
        // No such app is there, so not even a real check could open one.
        try await expectRefusal(of: URL(filePath: folder).appending(path: "\(UUID().uuidString).app"))
    }

    @Test("A link to the Applications folder doesn't hide it")
    func linkToApplications() async throws {
        try await withTemporaryFolder("launch-checking-tests") { folder in
            let link = folder.appending(path: "Build")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(filePath: "/Applications"))
            try await expectRefusal(of: link.appending(path: "\(UUID().uuidString).app"))
        }
    }

    private func expectRefusal(of app: URL) async throws {
        let failure = await #expect(throws: Failure.self) { try await mac.check(noWindow, at: app) }
        #expect(failure?.description.contains(" is in the Applications folder. ") == true)
        #expect(mac.launches == 0)
    }

    @Test("Without a complete list of what runs, nothing is launched, and a running copy stays as it is",
          arguments: [window, noWindow], BadList.allCases)
    func launchWithoutProcessList(rule: WindowRule, problem: BadList) async throws {
        mac.alreadyRunning = [100]
        mac.badList = (reading: 1, problem: problem)
        #expect(try await mac.failure(rule) == noProcessList)
        #expect(mac.launches == 0 && !mac.app.wasAsked && !mac.app.wasForced)
    }

    @Test("Only an app that updates itself with Sparkle is told not to check for updates")
    func updateChecks() async throws {
        let usual = ["-ApplePersistenceIgnoreState", "YES"]
        let withoutUpdateChecks = ["-ApplePersistenceIgnoreState", "YES", "-SUEnableAutomaticChecks", "NO"]
        let plain = try await openingArguments()
        #expect(plain == [usual, usual])
        let withAnotherFramework = try await openingArguments(framework: "Another.framework")
        #expect(withAnotherFramework == [usual, usual])
        let withSparkle = try await openingArguments(framework: "Sparkle.framework")
        #expect(withSparkle == [withoutUpdateChecks, withoutUpdateChecks])
        let withFeed = try await openingArguments(information: ["SUFeedURL": "https://example.com/feed.xml"])
        #expect(withFeed == [withoutUpdateChecks, withoutUpdateChecks])
    }

    /// What the launch and then the reopening give an app that has this in its Info.plist and carries this framework.
    private func openingArguments(information: [String: String] = [:], framework: String? = nil) async throws
        -> [[String]] {
        let mac = PretendMac()
        _ = try await mac.check(noWindow, information: information, framework: framework)
        return mac.arguments
    }

    @Test("A copy that was already running is never quit, even when macOS answers the launch with it",
          arguments: [window, noWindow], ["an.app", "another.app"])
    func launchReachesRunningCopy(rule: WindowRule, identifier: String) async throws {
        mac.alreadyRunning = [100]
        mac.app.bundleIdentifier = identifier
        #expect(try await mac.failure(rule)?.contains(" reached process 100, which was already running") == true)
        #expect(!mac.app.wasAsked && !mac.app.wasForced && mac.openings == 0)
    }

    @Test("A launched copy without a process number fails and is left alone, even one that follows its window rule",
          arguments: [window, noWindow], [pid_t(-1), 0])
    func launchWithoutProcessNumber(rule: WindowRule, process: pid_t) async throws {
        let mac = PretendMac(process: process)
        if rule == window { mac.app.windows = [(.zero, sized(800, 600))] }
        let failure = try #require(try await mac.failure(rule))
        #expect(failure.hasPrefix("Launching ") && failure.hasSuffix(
            " gave a copy without a process number. Nothing shows that the check started that copy, so it was left "
                + "alone. It may still be running."))
        #expect(mac.launches == 1 && mac.openings == 0)
        #expect(!mac.app.wasAsked && !mac.app.wasForced)
    }

    @Test("Without a window list there is nothing to pass on", arguments: [window, noWindow])
    func noWindowList(rule: WindowRule) async throws {
        mac.listsWindows = false
        mac.app.windows = [(.zero, sized(800, 600))]
        #expect(try await mac.failure(rule)?.hasPrefix("The check got no window list") == true)
        #expect(mac.app.wasAsked)
    }

    @Test("While the display sleeps, nothing is launched", arguments: [window, noWindow])
    func sleepingDisplay(rule: WindowRule) async throws {
        mac.displaySleeps = .zero
        #expect(try await mac.failure(rule) == displayAsleep)
        #expect(mac.launches == 0)
    }

    @Test("A display that falls asleep stops the check, which would have passed, and the app is quit",
          arguments: [(window, 1), (noWindow, 1), (noWindow, 5)])
    func displayFallsAsleep(rule: WindowRule, sleeps: Int) async throws {
        if rule == window { mac.app.windows = [(.seconds(2), sized(680, 460))] }
        mac.displaySleeps = .seconds(sleeps)
        #expect(try await mac.failure(rule) == displayAsleep)
        #expect(mac.app.wasAsked && mac.openings == (sleeps < 3 ? 0 : 1))
    }

    @Test("A bundle without the expected identifier is never launched")
    func wrongBundle() async throws {
        #expect(try await mac.failure(window, bundle: "another.app")?.hasSuffix("is another.app, not an.app.") == true)
        #expect(try await mac.failure(window, bundle: nil)?.hasSuffix("has no bundle identifier.") == true)
        #expect(mac.launches == 0)
    }

    @Test("A command with a side that a window's size can't hold exactly launches nothing",
          arguments: ["--window", "--no-window"], ["9223372036854775807x460", "460x9223372036854775807",
                                                   "9007199254740993x460", "460x9007199254740993"])
    func impossibleSize(rule: String, size: String) async throws {
        // The app is one that the check would launch and accept or reject if the size were an ordinary one.
        await #expect(throws: Failure("\(rule) needs a size such as 680x460, not \"\(size)\".")) {
            let options = try Options(["Example.app", "--identifier", "an.app", rule, size])
            return try await mac.check(options.rule)
        }
        #expect(mac.launches == 0 && mac.openings == 0)
    }

    @Test("A process with another identifier fails and is quit")
    func wrongProcess() async throws {
        mac.app.bundleIdentifier = "another.app"
        #expect(try await mac.failure(window) == "The launched process is another.app, not an.app.")
        #expect(mac.app.wasAsked)
    }

    @Test("A launch that macOS refuses, that never finishes or that ends early fails", arguments: [window, noWindow])
    func badLaunch(rule: WindowRule) async throws {
        mac.launchError = Failure("on purpose")
        #expect(try await mac.failure(rule)?.hasPrefix("Could not launch ") == true)
        mac.launchError = nil
        mac.app.finishesLaunching = .seconds(60)
        #expect(try await mac.failure(rule) == "an.app didn't finish launching within 15 seconds.")
        #expect(mac.app.wasAsked)

        let early = PretendMac()
        early.app.ends = .milliseconds(100)
        #expect(try await early.failure(rule) == "an.app ended during its launch.")
    }

    @Test("Launching has 15 seconds too",
          arguments: [14_900, 15_000, 15_100], [0, 120])
    func launchDeadline(finishes: Int, oversleeps: Int) async throws {
        // With sleeps that last 0.12 seconds too long, the last looks are at 14.96 and 15.12 seconds. The one after
        // the deadline doesn't count, even though the app has finished by then.
        let mac = PretendMac(oversleeps: .milliseconds(oversleeps))
        mac.app.finishesLaunching = .milliseconds(finishes)
        mac.app.windows = [(.zero, sized(800, 600))]
        let passes = finishes <= (oversleeps == 0 ? 15_000 : 14_960)
        #expect(try await mac.failure(window) == (passes ? nil : "an.app didn't finish launching within 15 seconds."))
        #expect(mac.app.wasAsked)
    }

    @Test("An app that doesn't quit when it is asked fails and is forced to")
    func refusesToQuit() async throws {
        mac.app.windows = [(.zero, sized(800, 600))]
        mac.app.quitsWhenAsked = false
        #expect(try await mac.failure(window)
            == "an.app didn't end within 10 seconds of a quit request, so it was forced to.")
        #expect(mac.app.wasForced)
    }

    @Test("The app has 10 seconds to end, and only one that hasn't ended by then is forced to",
          arguments: [9_900, 10_000, 10_100])
    func quitDeadline(takes: Int) async throws {
        mac.app.windows = [(.zero, sized(800, 600))]
        mac.app.takesToQuit = .milliseconds(takes)
        let failure = try await mac.failure(window)
        #expect(failure == (takes <= 10_000 ? nil
            : "an.app didn't end within 10 seconds of a quit request, so it was forced to."))
        #expect(mac.app.wasForced == (takes > 10_000))
    }

    @Test("An end that is first seen after 10 seconds, because a sleep lasted too long, fails without being forced",
          arguments: [9_900, 10_000, 10_050, 10_100])
    func endSeenLate(takes: Int) async throws {
        // With sleeps that last 0.12 seconds too long, the last looks are 9.9 and 10.12 seconds after the request.
        let mac = PretendMac(oversleeps: .milliseconds(120))
        mac.app.windows = [(.zero, sized(800, 600))]
        mac.app.takesToQuit = .milliseconds(takes)
        let failure = try await mac.failure(window)
        #expect(failure == (takes == 9_900 ? nil : "an.app wasn't seen to end within 10 seconds of a quit request. "
            + "The check first saw that it had ended after that."))
        #expect(mac.app.wasAsked && !mac.app.wasForced)
    }

    @Test("An app that ends without having got the quit request fails, because it may have ended by itself",
          arguments: [0, 5_000, 10_000])
    func endsUnasked(after time: Int) async throws {
        mac.app.windows = [(.zero, sized(800, 600))]
        mac.app.getsRequest = false
        mac.app.endsUnasked = .milliseconds(time)
        #expect(try await mac.failure(window) == "macOS didn't deliver the quit request to an.app, which ended all the "
            + "same. It may have ended by itself, so nothing shows that it quits when it is asked to.")
        #expect(mac.app.wasAsked && !mac.app.wasForced)
    }

    @Test("An app that doesn't get the quit request and goes on running has 10 seconds too, and is then forced to end",
          arguments: [true, false])
    func survivesUndeliveredRequest(endsWhenForced: Bool) async throws {
        mac.app.windows = [(.zero, sized(800, 600))]
        mac.app.getsRequest = false
        mac.app.endsWhenForced = endsWhenForced
        #expect(try await mac.failure(window) == "an.app didn't end within 10 seconds of a quit request"
            + (endsWhenForced ? ", so it was forced to." : ". " + mayStillRun(100)))
        #expect(mac.app.wasForced && mac.clock.now.time >= .seconds(10))
    }

    @Test("What failed first is still reported when the quit request isn't delivered", arguments: [true, false])
    func undeliveredRequestAfterFailure(endsAtOnce: Bool) async throws {
        mac.app.windows = [(.zero, sized(800, 600))]
        mac.app.getsRequest = false
        mac.app.endsUnasked = endsAtOnce ? Duration.zero : nil
        mac.app.endsWhenForced = false
        #expect(try await mac.failure(noWindow) == "an.app showed a 800 by 600 window on screen at its launch, and "
            + "should show none." + (endsAtOnce ? "" : " " + mayStillRun(100)))
        #expect(mac.app.wasAsked && mac.app.wasForced == !endsAtOnce)
    }

    @Test("A copy that survives both requests is reported, and never as one that ended")
    func survives() async throws {
        mac.app.windows = [(.zero, sized(800, 600))]
        mac.app.quitsWhenAsked = false
        mac.app.endsWhenForced = false
        #expect(try await mac.failure(window) == "an.app didn't end within 10 seconds of a quit request. "
            + mayStillRun(100))
        #expect(mac.app.wasForced)
    }

    @Test("What failed first is still reported when the copy then survives both requests")
    func survivesAfterFailure() async throws {
        mac.app.windows = [(.zero, sized(800, 600))]
        mac.app.quitsWhenAsked = false
        mac.app.endsWhenForced = false
        #expect(try await mac.failure(noWindow) == "an.app showed a 800 by 600 window on screen at its launch, and "
            + "should show none. " + mayStillRun(100))
        #expect(mac.app.wasForced)
    }

    @Test("An interrupted check reports a copy that survives both requests")
    func survivesInterruption() async {
        mac.app.quitsWhenAsked = false
        mac.app.endsWhenForced = false
        mac.interruptsCheck = true
        let check = Task { try await mac.check(noWindow) }
        await #expect(throws: Failure("The launch check was interrupted. " + mayStillRun(100))) {
            try await check.value
        }
        #expect(mac.app.wasForced)
    }

    @Test("An interrupted check still quits the app, by force if it has to", arguments: [true, false])
    func interrupted(quitsWhenAsked: Bool) async {
        mac.app.quitsWhenAsked = quitsWhenAsked
        mac.interruptsCheck = true
        // In a task of its own, because the pretend interruption cancels the task the check runs in.
        let check = Task { try await mac.check(noWindow) }
        await #expect(throws: CancellationError.self) { try await check.value }
        #expect(mac.app.wasAsked && mac.app.wasForced == !quitsWhenAsked)
    }
}
