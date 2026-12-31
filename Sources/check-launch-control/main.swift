// The control for check-launch: shows on this Mac that the check accepts what it should and, above all, that it can
// fail. See README.md. It takes about 40 seconds and opens small apps, so it needs a desktop session whose display is
// awake.
//
// Exits 0 only when every check below went as it should, and 2 for a mistake in the command.
import Foundation
import ToolSupport

/// A window's size in points, with its title bar.
struct Size {
    let width, height: Int
    /// As the check takes it.
    var option: String { "\(width)x\(height)" }
    /// As the check writes it.
    var words: String { "\(width) by \(height)" }
}

/// What the control has the check look for. An app's project gives what its own check is given, so that the control
/// proves the check with that.
struct Options {
    static let usage = """
        Usage: check-launch-control [--identifier BUNDLE_ID] [--size WIDTHxHEIGHT]
        Shows on this Mac that check-launch accepts what it should and can fail, with small apps of its own.
          --identifier  The bundle identifier that those apps have. Without it, one of the control's own.
          --size        The size from which a window counts, in points. Without it, 360x64.
        """

    let identifier: String
    let size: Size

    /// Nil when there is a mistake in the command. Giving an option twice is one: the control would prove only one of
    /// the two values, and pass.
    init?(_ arguments: [String]) {
        var identifier: String?, size: Size?
        var rest = arguments[...]
        while let option = rest.popFirst() {
            guard let value = rest.popFirst(), !value.isEmpty, !value.hasPrefix("-") else { return nil }
            switch option {
            case "--identifier" where identifier == nil:
                identifier = value
            case "--size" where size == nil:
                let sides = value.split(separator: "x", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
                // A window's size is a floating-point one, and the check refuses a side that it can't hold exactly.
                guard sides.count == 2, sides.allSatisfy({ $0 > 0 && Int(exactly: Double($0)) == $0 }) else {
                    return nil
                }
                size = Size(width: sides[0], height: sides[1])
            default:
                return nil
            }
        }
        self.identifier = identifier ?? "check-launch-control.fixture"
        self.size = size ?? Size(width: 360, height: 64)
    }
}

/// A small app made for the control.
struct Fixture {
    let app: URL
    let identifier: String
    var name: String { app.deletingPathExtension().lastPathComponent }
    var executable: URL { app.appending(path: "Contents/MacOS/\(name)") }
}

/// The apps that the control has the check open. Checks that run at the same time each have an app at a path of its
/// own, because the control tells the copies apart by their paths.
struct Fixtures {
    /// One shows a window of exactly the size at its launch, one only when it is opened again, and one never does.
    let always, onReopening, never: Fixture
    /// Second copies of the one that never shows a window, in other folders.
    let elsewhere, neverWaiting: Fixture
    /// Two copies of one that shows two windows at its launch, each a point too small on one side.
    let tooSmall, tooSmallWaiting: Fixture
    /// One that allows only a single copy of itself.
    let onlyOneCopy: Fixture

    var all: [Fixture] {
        [always, onReopening, never, elsewhere, neverWaiting, tooSmall, tooSmallWaiting, onlyOneCopy]
    }
}

@MainActor struct Control {
    private typealias Part = @MainActor @Sendable () async throws -> Void

    private static let tail = URL(filePath: "/usr/bin/tail")

    let options: Options
    let check: URL
    let fixtureProgram: URL
    let folder: URL
    /// The apps, which are in the control's own folder, and the reader. That folder's name is new each time, so this
    /// can reach no program that the control didn't start.
    private let own: OwnPrograms<ContinuousClock>

    init(_ options: Options, check: URL, fixtureProgram: URL, folder: URL) {
        self.options = options
        self.check = check
        self.fixtureProgram = fixtureProgram
        self.folder = folder
        own = OwnPrograms(in: folder.path, look: currentSnapshot, ask: { _ = kill($0, SIGTERM) },
                          clock: ContinuousClock())
    }

    func run() async throws {
        let fixtures = try await makeFixtures()
        // A program that only reads the apps' executables, as a backup does. Nothing may take it for a copy of them, or
        // end it with them.
        let process = Process()
        process.executableURL = Self.tail
        process.arguments = ["-f"] + fixtures.all.map(\.executable.path)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        // Others may run this program too, so only the object that started the reader can say whether it still runs.
        // `own` keeps that object, which also collects the reader's exit. Before that, macOS could still list it.
        let reader = own.add((process: process.processIdentifier, path: Self.tail.path),
                             isAlive: { process.isRunning })

        // From here on something of the control's may be running, so whatever stops it, it ends all of that first.
        try await own.endAll(after: { try await checkEverything(fixtures, reader) }, report: { problem in
            complain("The control's apps, from \(folder.path), or its reader may still be running. \(problem)")
        })
    }

    private func checkEverything(_ fixtures: Fixtures, _ reader: OwnProcess) async throws {
        guard try own.isRunning(reader) else {
            throw Failure("The control can't see its own reader run, so it couldn't tell if something ended it.")
        }
        try await refuseToOpen(fixtures.always)

        // First while no other app of the control's runs.
        try await checkWindows(of: fixtures)
        // The check has just accepted both apps, so what fails it here is the missing list.
        try await together([(fixtures.never, "--no-window"), (fixtures.always, "--window")].map { fixture, rule in
            { try await expect(1, "got no window list", from: fixture, rule, size, "--without-window-list") }
        })
        try await interrupt(fixtures.never)

        // Then while a second copy runs, as a person's installed app does while a newly built one is checked. The check
        // must still reach the copy it launched, and leave this one alone.
        let other = fixtures.elsewhere
        let otherCopy = try await start(other, "-n")
        print("Another copy is running, as process \(otherCopy.process).")
        // Two of these wait the check's whole 15 seconds for a window. So everything that needn't have the Mac to
        // itself goes beside them, and no check may take another app's window for one of the app it launched.
        try await together([
            { try await checkWindows(of: fixtures) },
            { try await expect(1, unopened, from: fixtures.neverWaiting, "--window", size,
                               seeing: "Its windows: none.") },
            { try await expect(1, unopened, from: fixtures.tooSmallWaiting, "--window", size,
                               seeing: "\(narrower.words) window", "\(shorter.words) window") },
            // The one before this shows that the windows that don't count here are really there.
            { try await expect(0, accepted, from: fixtures.tooSmall, "--no-window", size) },
            { try await leaveAlone(fixtures.onlyOneCopy, sparing: reader) },
        ])
        guard try own.isOnlyCopy(otherCopy) else {
            throw Failure("Nothing shows that the other copy, process \(otherCopy.process), is still running and is "
                          + "the only one. The check must leave it running.")
        }
        // Now that copy ends, and the program that only reads its executable must not end with it.
        try await own.endCopies(of: other.executable.path, sparing: reader)
        print("The other copy ended, and the program that only read its executable still ran.")
    }

    private var size: String { options.size.option }
    private var narrower: Size { Size(width: options.size.width - 1, height: options.size.height) }
    private var shorter: Size { Size(width: options.size.width, height: options.size.height - 1) }
    private var accepted: String { "\(options.identifier) (process " }
    private var unopened: String { "opened no window of at least \(options.size.words) within 15 seconds." }

    /// Requires the check to refuse what it may not open. None of these opens an app, so they needn't wait for each
    /// other.
    private func refuseToOpen(_ fixture: Fixture) async throws {
        let another = "\(options.identifier).another"
        var parts: [Part] = [{
            try await expect(1, "is \(options.identifier), not \(another).", from: fixture, "--no-window", size,
                             identifier: another)
        }]
        // An app that isn't there, so nothing could open even if the check didn't refuse it. The second path is the
        // same folder by the volume it is on.
        for applications in ["/Applications", "/System/Volumes/Data/Applications"] {
            let absent = Fixture(app: URL(filePath: "\(applications)/\(folder.lastPathComponent).app"),
                                 identifier: options.identifier)
            parts.append {
                try await expect(1, " is in the Applications folder.", from: absent, "--no-window", size)
            }
        }
        // A side that a window's size can't hold exactly is a mistake in the command.
        for rule in ["--window", "--no-window"] {
            for size in ["\(Int.max)x64", "360x\(Int.max)"] {
                parts.append { try await expect(2, "needs a size such as", from: fixture, rule, size) }
            }
        }
        try await together(parts)
    }

    /// Requires the check to accept and reject an app for the window it shows or doesn't, one after the other.
    private func checkWindows(of fixtures: Fixtures) async throws {
        let shown = "showed a \(options.size.words) window", none = "and should show none."
        try await expect(1, shown, from: fixtures.always, "--no-window", size, seeing: "at its launch, \(none)")
        try await expect(1, shown, from: fixtures.onReopening, "--no-window", size,
                         seeing: "when it was opened again, \(none)")
        try await expect(0, accepted, from: fixtures.never, "--no-window", size)
        try await expect(0, accepted, from: fixtures.always, "--window", size,
                         seeing: "opened a \(options.size.words) window")
    }

    /// Does all of these at the same time. When one fails, it stops the others and waits for them to end.
    private func together(_ parts: [Part]) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for part in parts { group.addTask { try await part() } }
            // `waitForAll` would let the others finish first.
            for try await _ in group {}
        }
    }

    /// Requires the check to exit with this status and to say all of this about an app, and then to have left no copy
    /// of it.
    private func expect(_ status: Int32, _ words: String, from fixture: Fixture, _ rule: String...,
                        identifier: String? = nil, seeing more: String...) async throws {
        let identifier = identifier ?? fixture.identifier
        let result = try await ToolSupport.run(check, [fixture.app.path, "--identifier", identifier] + rule)
        let asked = "\(fixture.name) \(rule.joined(separator: " "))"
        try Task.checkCancellation()
        let expected = [words] + more
        guard result.status == status, expected.allSatisfy({ result.output.contains($0) }) else {
            throw Failure("\(asked): expected status \(status) and \(expected), but got status \(result.status) and: "
                          + result.output)
        }
        try await expectNoCopy(of: fixture)
        print("\(status == 0 ? "Accepted" : "Rejected"), as it should be: \(asked): \(result.output)", terminator: "")
    }

    /// Checks an app that allows only one copy, while a copy of it runs, and then ends that copy. What macOS does with
    /// such a launch is its own choice, so any answer from the check will do, as long as it leaves that copy running
    /// and no other.
    private func leaveAlone(_ fixture: Fixture, sparing reader: OwnProcess) async throws {
        let copy = try await start(fixture)
        let arguments = [fixture.app.path, "--identifier", fixture.identifier, "--no-window", size]
        let result = try await ToolSupport.run(check, arguments)
        try Task.checkCancellation()
        // Another copy may need a moment to end. Waiting can't hide that this one ended: once a look has shown that,
        // no later process counts as this one.
        var isOnlyCopy = try own.isOnlyCopy(copy)
        for _ in 0..<50 where !isOnlyCopy {
            try await Task.sleep(for: .milliseconds(100))
            isOnlyCopy = try own.isOnlyCopy(copy)
        }
        guard isOnlyCopy else {
            let seen = try copies(of: fixture).map(\.process).sorted()
            throw Failure("\(fixture.name): nothing shows that process \(copy.process) is still running and is its "
                          + "only copy. Copies seen now: \(seen). The check ended with status \(result.status) and: "
                          + result.output)
        }
        print("Left alone, as it should be: \(fixture.name), process \(copy.process). The check ended with status "
              + "\(result.status): \(result.output)", terminator: "")
        try await own.endCopies(of: fixture.executable.path, sparing: reader)
    }

    /// Interrupts the check while it watches an app, which must then be quit all the same.
    private func interrupt(_ fixture: Fixture) async throws {
        let arguments = [fixture.app.path, "--identifier", fixture.identifier, "--no-window", size]
        let running = Task { try await ToolSupport.run(check, arguments) }
        var problem: (any Error)?
        do { _ = try await waitForCopy(of: fixture) } catch { problem = error }
        // Even when no copy was seen, wait until the check has ended. Until then it could still launch one.
        running.cancel()
        let result = try await running.value
        if let problem { throw problem }
        guard result.status == 128 + SIGTERM else {
            throw Failure("Interrupted, the check should end by SIGTERM, but got status \(result.status) and: "
                          + result.output)
        }
        try await expectNoCopy(of: fixture)
        print("Interrupted, the check quit the app it had launched.")
    }

    /// The copies of an app that are seen running now. When it can't list what runs, it throws instead of finding none.
    private func copies(of fixture: Fixture) throws -> [OwnProcess] { try own.copies(of: fixture.executable.path) }

    /// Opens an app without the check, as a person does, but behind the others. Its identifier can be a real app's, so
    /// it is told, as the check tells an app, to leave alone the windows that macOS has saved for that one.
    private func start(_ fixture: Fixture, _ flags: String...) async throws -> OwnProcess {
        try await succeed("/usr/bin/open", ["-g"] + flags
                          + [fixture.app.path, "--args", "-ApplePersistenceIgnoreState", "YES"])
        return try await waitForCopy(of: fixture)
    }

    private func waitForCopy(of fixture: Fixture) async throws -> OwnProcess {
        for _ in 0..<100 {
            if let copy = try copies(of: fixture).first { return copy }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure("\(fixture.name) didn't start within 10 seconds.")
    }

    /// Requires that the check has left no copy of an app, including any that the control has seen itself. The control
    /// doesn't end one here, since that is what the check had to do.
    private func expectNoCopy(of fixture: Fixture) async throws {
        do { try await own.expectNoCopies(of: fixture.executable.path) } catch let failure as Failure {
            throw Failure("The check may have left \(fixture.name) running. \(failure)")
        }
    }

    /// Makes the apps. This opens none of them.
    private func makeFixtures() async throws -> Fixtures {
        let identifier = options.identifier
        let always = try await make("WindowAlways", identifier, showing: [options.size], at: "launch")
        let onReopening = try await make("WindowOnReopening", identifier, showing: [options.size], at: "reopen")
        let never = try await make("NoWindow", identifier)
        let tooSmall = try await make("SmallWindows", identifier, showing: [narrower, shorter], at: "launch")
        // With an identifier that no other app has, whatever `--identifier` says: it is new in each run, as the name of
        // the folder is. When this app is opened while it runs, macOS picks the copy that answers, and that must never
        // be somebody's real app or another of the control's.
        let onlyOneCopy = try await make("OnlyOneCopy", "\(folder.lastPathComponent).only-one-copy",
                                         allowsOneCopy: true)
        return Fixtures(always: always, onReopening: onReopening, never: never,
                        elsewhere: try copy(never, into: "Elsewhere"), neverWaiting: try copy(never, into: "Waiting"),
                        tooSmall: tooSmall, tooSmallWaiting: try copy(tooSmall, into: "Waiting"),
                        onlyOneCopy: onlyOneCopy)
    }

    /// Makes an app from the fixture program, with an ad hoc signature.
    private func make(_ name: String, _ identifier: String, showing windows: [Size] = [], at moment: String? = nil,
                      allowsOneCopy: Bool = false) async throws -> Fixture {
        let fixture = Fixture(app: folder.appending(path: "\(name).app"), identifier: identifier)
        try FileManager.default.createDirectory(at: fixture.executable.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixtureProgram, to: fixture.executable)
        var info: [String: Any] = ["CFBundleExecutable": name, "CFBundleIdentifier": identifier,
                                   "CFBundlePackageType": "APPL"]
        info["LaunchFixtureMoment"] = moment
        info["LaunchFixtureSizes"] = windows.map { [$0.width, $0.height] }
        info["LSMultipleInstancesProhibited"] = allowsOneCopy
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: fixture.app.appending(path: "Contents/Info.plist"))
        try await succeed("/usr/bin/codesign", ["--sign", "-", "--force", fixture.app.path])
        return fixture
    }

    /// Copies an app into another folder.
    private func copy(_ fixture: Fixture, into name: String) throws -> Fixture {
        let another = folder.appending(path: name)
        try FileManager.default.createDirectory(at: another, withIntermediateDirectories: true)
        let copy = Fixture(app: another.appending(path: fixture.app.lastPathComponent), identifier: fixture.identifier)
        try FileManager.default.copyItem(at: fixture.app, to: copy.app)
        return copy
    }

    private func succeed(_ program: String, _ arguments: [String]) async throws {
        let result = try await ToolSupport.run(URL(filePath: program), arguments)
        guard result.status == 0 else {
            throw Failure("\(program) ended with status \(result.status): \(result.output)")
        }
    }
}

guard let options = Options(Array(CommandLine.arguments.dropFirst())) else { fail(Options.usage, status: 2) }
guard let programs = Bundle.main.executableURL?.deletingLastPathComponent() else { fail("Where am I?") }
let check = programs.appending(path: "check-launch"), fixtureProgram = programs.appending(path: "LaunchFixture")
for program in [check, fixtureProgram] where !FileManager.default.isExecutableFile(atPath: program.path) {
    fail("\(program.path) is missing. Build the whole package first, with swift build.")
}
await runUntilInterrupted {
    do {
        try await withTemporaryFolder("check-launch-control") { folder in
            try await Control(options, check: check, fixtureProgram: fixtureProgram, folder: folder).run()
        }
        print("The control passed, for \(options.identifier) and windows from \(options.size.words).")
        return 0
    } catch {
        complain(error is CancellationError ? "The control was interrupted." : "The control failed. \(error)")
        return 1
    }
}
