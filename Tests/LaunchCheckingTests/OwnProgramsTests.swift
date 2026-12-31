import Darwin
import Testing
import ToolSupport

/// A program on a pretend Mac. Its times are on the clock.
struct PretendProgram {
    let process: pid_t
    let path: String
    var starts = Duration.zero
    /// When it ends by itself, or nil for never.
    var ends: Duration?
    var endsWhenAsked = false
    /// While macOS can't say which file it runs.
    var unreadable: Range<Duration>?

    func runs(at time: Duration) -> Bool { time >= starts && ends.map { time < $0 } ?? true }
    func isReadable(at time: Duration) -> Bool { unreadable.map { !$0.contains(time) } ?? true }
}

/// What runs on a pretend Mac: an app of the tool's, a reader that the tool started, two processes of others, and
/// whatever a test adds.
@MainActor final class PretendPrograms {
    let clock: PretendClock
    var app = PretendProgram(process: 100, path: "/own/app")
    var reader = PretendProgram(process: 200, path: "/usr/bin/tail", endsWhenAsked: true)
    var more: [PretendProgram] = []
    /// While reading the list of processes fails.
    var listFails: Range<Duration>?
    /// What another task does with the tool's own programs before each look, while the one that looks slept.
    var beforeLook: (() throws -> Void)?
    private(set) var asked: Set<pid_t> = []
    /// What the tool reported next to the failure of its work.
    var reports: [String] = []

    init(oversleeps: Duration) { clock = PretendClock(oversleeps: oversleeps) }

    /// Whether the reader itself still runs, and not only another process with its number.
    var readerIsAlive: Bool { reader.runs(at: clock.now.time) }

    func look() throws -> Snapshot {
        if let other = beforeLook {
            // It looks too, and nothing comes before that.
            beforeLook = nil
            defer { beforeLook = other }
            try other()
        }
        let now = clock.now.time
        if let listFails, listFails.contains(now) { throw Failure("on purpose") }
        let running = ([app, reader] + more).filter { $0.runs(at: now) }
        // Of the other two, the tool may look into one only.
        var programs: [Program] = [(process: 300, path: "/other/app")]
        for program in running where program.isReadable(at: now) { programs.append((program.process, program.path)) }
        return Snapshot(processes: Set(running.map(\.process)).union([1, 300]), programs: programs)
    }

    func ask(_ process: pid_t) {
        asked.insert(process)
        if process == app.process, app.endsWhenAsked { app.ends = clock.now.time }
        if process == reader.process, reader.endsWhenAsked { reader.ends = clock.now.time }
    }
}

/// A tool on a pretend Mac, which knows only the reader that it started.
@MainActor struct PretendTool {
    let mac: PretendPrograms
    let own: OwnPrograms<PretendClock>
    let reader: OwnProcess

    init(oversleeps: Duration = .zero) {
        let mac = PretendPrograms(oversleeps: oversleeps)
        self.mac = mac
        own = OwnPrograms(in: "/own", look: { try mac.look() }, ask: { mac.ask($0) }, clock: mac.clock)
        reader = own.add((process: mac.reader.process, path: mac.reader.path), isAlive: { mac.readerIsAlive })
    }
}

/// From 0.1 seconds on, for longer than any wait.
private let fromThenOn = Duration.milliseconds(100) ..< Duration.seconds(60)

private func unconfirmed(_ more: String) -> Failure {
    Failure("Nothing confirmed within 10 seconds that everything has ended. \(more)")
}

private let notForASecond = "The last look showed none running, but not for a whole second in that time."
private let readerNotSeen = "Nothing shows that process 200, which only read /own/app, is still running."

@Suite("A tool's own programs") @MainActor
struct OwnProgramsTests {
    let tool = PretendTool()
    var mac: PretendPrograms { tool.mac }
    var own: OwnPrograms<PretendClock> { tool.own }
    var reader: OwnProcess { tool.reader }

    // MARK: How long it takes

    @Test("The end counts once a program has been gone for a second, up to exactly 10 seconds",
          arguments: [100, 3_000, 9_000])
    func ends(at time: Int) async throws {
        mac.app.ends = .milliseconds(time)
        try await own.endCopies(of: "/own/app", sparing: reader)
        #expect(mac.clock.now.time == .milliseconds(time + 1_000))
        #expect(mac.asked == [100])
    }

    @Test("An end that can't have lasted a second by the deadline isn't confirmed", arguments: [9_100, 10_000])
    func endsTooLate(at time: Int) async throws {
        mac.app.ends = .milliseconds(time)
        await #expect(throws: unconfirmed(notForASecond)) { try await own.expectNoCopies(of: "/own/app") }
    }

    @Test("A confirmation that comes after the deadline, because a sleep lasted too long, doesn't count")
    func confirmedTooLate() async throws {
        // With sleeps that last 0.12 seconds too long, the first look without it is at 9.02 seconds, the last one
        // before the deadline at 9.9 and the next at 10.12.
        let late = PretendTool(oversleeps: .milliseconds(120))
        late.mac.app.ends = .seconds(9)
        await #expect(throws: unconfirmed(notForASecond)) { try await late.own.expectNoCopies(of: "/own/app") }
        #expect(late.mac.clock.now.time == .milliseconds(10_120))
    }

    @Test("A program that appears 0.95 seconds after the first look isn't missed")
    func appearsLate() async throws {
        mac.app.starts = .milliseconds(950)
        mac.app.ends = .seconds(2)
        try await own.expectNoCopies(of: "/own/app")
        #expect(mac.clock.now.time == .seconds(3))
        #expect(mac.asked.isEmpty)
    }

    @Test("After a look that failed, the second starts anew")
    func listFailsOnce() async throws {
        mac.app.ends = .zero
        mac.listFails = Duration.milliseconds(500) ..< Duration.milliseconds(800)
        try await own.expectNoCopies(of: "/own/app")
        #expect(mac.clock.now.time == .milliseconds(1_800))
    }

    @Test("A wait goes by its own looks and its own program, whatever another task looks for meanwhile")
    func otherTaskLooks() async throws {
        mac.app.ends = .seconds(3)
        mac.more = [PretendProgram(process: 101, path: "/own/other")]
        mac.beforeLook = { [own] in
            let others = try own.copies(of: "/own/other")
            #expect(others.map(\.process) == [101])
        }
        // It keeps `own`, which keeps `mac`.
        defer { mac.beforeLook = nil }
        try await own.endCopies(of: "/own/app", sparing: reader)
        #expect(mac.clock.now.time == .seconds(4))
        #expect(mac.asked == [100])
        await #expect(throws: unconfirmed("Not known to have ended: process 101.")) {
            try await own.expectNoCopies(of: "/own/other")
        }
    }

    // MARK: What counts as ended

    @Test("A program that never ends is reported")
    func neverEnds() async throws {
        await #expect(throws: unconfirmed("Not known to have ended: process 100.")) {
            try await own.endCopies(of: "/own/app", sparing: reader)
        }
        #expect(mac.asked == [100])
    }

    /// Has the tool see the app, and then goes on by 0.1 seconds.
    private func see() async throws {
        let copies = try own.copies(of: "/own/app")
        #expect(copies.map(\.process) == [100])
        try await mac.clock.sleep(for: .milliseconds(100))
    }

    /// Has the tool see the app while its file can be read, and then never again.
    private func seeThenLoseFile() async throws {
        mac.app.unreadable = fromThenOn
        try await see()
    }

    @Test("A process that was seen counts as running while its file can't be read, until it has really ended")
    func unreadableThenEnds() async throws {
        try await seeThenLoseFile()
        mac.app.ends = .seconds(3)
        let copies = try own.copies(of: "/own/app")
        #expect(copies.isEmpty)
        try await own.endCopies(of: "/own/app", sparing: reader)
        #expect(mac.clock.now.time == .seconds(4))
        // Without its file, nothing shows that the process is still the tool's own.
        #expect(mac.asked.isEmpty)
    }

    @Test("A process that was seen and whose file can't be read any more stays in doubt while it runs")
    func unreadableForGood() async throws {
        try await seeThenLoseFile()
        await #expect(throws: unconfirmed("Not known to have ended: process 100.")) {
            try await own.expectNoCopies(of: "/own/app")
        }
        #expect(mac.asked.isEmpty)
    }

    @Test("Without a list nothing has ended, and a process that was seen is still named")
    func listFailsForGood() async throws {
        try await seeThenLoseFile()
        mac.app.ends = .seconds(3)
        mac.listFails = fromThenOn
        await #expect(throws: unconfirmed("The last look failed, because macOS gave no complete list of what runs. "
                                          + "Not known to have ended: process 100.")) {
            try await own.expectNoCopies(of: "/own/app")
        }
    }

    @Test("A process with a copy's number that now runs somebody else's file is in doubt, but isn't asked to end")
    func fileOfOthers() async throws {
        mac.app.ends = .milliseconds(100)
        mac.more = [PretendProgram(process: 100, path: "/other/app", starts: .milliseconds(100))]
        try await see()
        await #expect(throws: unconfirmed("Not known to have ended: process 100.")) {
            try await own.endCopies(of: "/own/app", sparing: reader)
        }
        #expect(mac.asked.isEmpty)
    }

    // MARK: What proves that a copy still runs

    /// Has the tool see the app, and then look again and again, every 0.1 seconds from the same moment on. Returns
    /// whether each of those looks proved that the app is still the only copy.
    private func lookAgain(_ looks: Int) async throws -> [Bool] {
        let copy = try #require(try own.copies(of: "/own/app").first)
        var proofs: [Bool] = []
        for _ in 0..<looks {
            let isOnlyCopy = try own.isOnlyCopy(copy)
            proofs.append(isOnlyCopy)
            try await mac.clock.sleep(for: .milliseconds(100))
        }
        return proofs
    }

    @Test("While a copy's file can't be read, nothing proves that it runs, and once it can be, that does")
    func fileMissing() async throws {
        mac.app.unreadable = Duration.milliseconds(100) ..< Duration.milliseconds(200)
        let proofs = try await lookAgain(3)
        #expect(proofs == [true, false, true])
    }

    @Test("A process that has run another file is no longer that copy, even when it runs the copy's file again",
          arguments: ["/own/other", "/other/app"])
    func fileChanges(to path: String) async throws {
        mac.app.ends = .milliseconds(100)
        mac.more = [PretendProgram(process: 100, path: path, starts: .milliseconds(100), ends: .milliseconds(200)),
                    PretendProgram(process: 100, path: "/own/app", starts: .milliseconds(200))]
        let proofs = try await lookAgain(3)
        #expect(proofs == [true, false, false])
    }

    @Test("Once a copy has gone, a process with its number and its file isn't that copy")
    func lookAlike() async throws {
        mac.app.ends = .milliseconds(100)
        mac.more = [PretendProgram(process: 100, path: "/own/app", starts: .milliseconds(200))]
        let proofs = try await lookAgain(3)
        #expect(proofs == [true, false, false])
    }

    @Test("A copy isn't the only one while another may be running, whether or not that one's file can be read")
    func anotherCopy() async throws {
        mac.more = [PretendProgram(process: 101, path: "/own/app", starts: .milliseconds(100), ends: .milliseconds(300),
                                   unreadable: Duration.milliseconds(200) ..< Duration.milliseconds(300))]
        let proofs = try await lookAgain(4)
        #expect(proofs == [true, false, false, true])
    }

    // MARK: The reader, interruption and failures

    /// Has the tool do this work and then end everything.
    private func endAll(after work: @MainActor () async throws -> Void) async throws {
        try await own.endAll(after: work, report: { problem in mac.reports.append(problem) })
    }

    @Test("The reader is looked for only once the copy has really ended, so its own end isn't missed",
          arguments: [2_000, 3_500])
    func readerEnds(at time: Int) async throws {
        try await seeThenLoseFile()
        mac.app.ends = .seconds(3)
        mac.reader.ends = .milliseconds(time)
        let failure = await #expect(throws: Failure.self) {
            try await own.endCopies(of: "/own/app", sparing: reader)
        }
        #expect(failure?.description.hasPrefix(readerNotSeen) == true)
        #expect(mac.clock.now.time == .seconds(4))
    }

    @Test("A process with the reader's number and file isn't the reader, whether or not a look came in between",
          arguments: [2_000, 2_500])
    func readerReplaced(at time: Int) async throws {
        mac.app.ends = .seconds(3)
        mac.reader.ends = .seconds(2)
        mac.more = [PretendProgram(process: 200, path: "/usr/bin/tail", starts: .milliseconds(time))]
        let failure = await #expect(throws: Failure.self) {
            try await own.endCopies(of: "/own/app", sparing: reader)
        }
        #expect(failure?.description.hasPrefix(readerNotSeen) == true)
    }

    @Test("A process that took over the reader's number and runs the same file isn't asked to end")
    func readerReplacedAtCleanUp() async throws {
        mac.app.ends = .zero
        mac.reader.ends = .zero
        mac.more = [PretendProgram(process: 200, path: "/usr/bin/tail")]
        await #expect(throws: unconfirmed("Not known to have ended: process 200.")) { try await endAll {} }
        #expect(mac.asked.isEmpty)
    }

    @Test("After the work, the reader and the apps are ended, and nobody else's program is asked to")
    func endsAll() async throws {
        mac.app.endsWhenAsked = true
        try await endAll {}
        #expect(mac.asked == [100, 200] && mac.reports.isEmpty)
        #expect(mac.clock.now.time == .milliseconds(1_100))
    }

    @Test("An interrupted tool still waits for a process that it saw, even once its file can't be read")
    func interrupted() async throws {
        mac.app.unreadable = fromThenOn
        mac.app.ends = .seconds(3)
        // In a task of its own, because the pretend interruption cancels the task the work runs in.
        let work = Task {
            try await endAll {
                _ = try own.copies(of: "/own/app")
                unsafe withUnsafeCurrentTask { unsafe $0?.cancel() }
                try Task.checkCancellation()
            }
        }
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(mac.clock.now.time == .seconds(4) && mac.asked == [100, 200] && mac.reports.isEmpty)
    }

    @Test("When the work and the clean-up both fail, the work's failure is thrown and the other one is reported")
    func bothFail() async throws {
        await #expect(throws: Failure("on purpose")) {
            try await endAll { throw Failure("on purpose") }
        }
        #expect(mac.reports == [unconfirmed("Not known to have ended: process 100.").description])
    }

    @Test("When only the clean-up fails, its failure is thrown")
    func cleanUpFails() async throws {
        await #expect(throws: unconfirmed("Not known to have ended: process 100.")) {
            try await endAll {}
        }
        #expect(mac.reports.isEmpty)
    }
}
