// The control for check-launch: shows on this Mac that the check accepts what it should and, above all, that it can
// fail. See README.md. It takes a minute or two and opens small apps, so it needs a desktop session.
//
// Exits 0 only when every check below went as it should.
import Foundation
import ToolSupport

/// A small app made for the control.
struct Fixture {
    static let identifier = "check-launch-control.fixture"
    /// A size its window reaches, and one it doesn't.
    static let small = "360x64", large = "2000x2000"

    let app: URL
    var name: String { app.deletingPathExtension().lastPathComponent }
    var executable: URL { app.appending(path: "Contents/MacOS/\(name)") }
}

/// The apps that the control has the check open.
struct Fixtures {
    /// One shows a window at its launch, one only when it is opened again, and one never does.
    let always, onReopening, never: Fixture
    /// One that allows only a single copy of itself.
    let onlyOneCopy: Fixture
    /// A second copy of the one that never shows a window, in another folder.
    let elsewhere: Fixture

    var all: [Fixture] { [always, onReopening, never, onlyOneCopy, elsewhere] }
}

@MainActor struct Control {
    private static let tail = URL(filePath: "/usr/bin/tail")

    let check: URL
    let fixtureProgram: URL
    let folder: URL
    /// The apps, which are in the control's own folder, and the reader. That folder's name is new each time, so this
    /// can reach no program that the control didn't start.
    private let own: OwnPrograms<ContinuousClock>

    init(check: URL, fixtureProgram: URL, folder: URL) {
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
        let always = fixtures.always, onReopening = fixtures.onReopening, never = fixtures.never
        let atLaunch = "at its launch, and should show none.", again = "when it was opened again, and should show none."
        let accepted = "\(Fixture.identifier) (process "

        guard try own.isRunning(reader) else {
            throw Failure("The control can't see its own reader run, so it couldn't tell if something ended it.")
        }
        try await expect(1, "is \(Fixture.identifier), not another.app.", from: always, "--no-window", Fixture.small,
                         identifier: "another.app")
        // An app that isn't there, so nothing could open even if the check didn't refuse it. The second path is the
        // same folder by the volume it is on.
        for applications in ["/Applications", "/System/Volumes/Data/Applications"] {
            let absent = Fixture(app: URL(filePath: "\(applications)/\(folder.lastPathComponent).app"))
            try await expect(1, " is in the Applications folder.", from: absent, "--no-window", Fixture.small)
        }
        // A side that a window's size can't hold exactly is a mistake in the command, so nothing opens.
        for rule in ["--window", "--no-window"] {
            for size in ["\(Int.max)x64", "360x\(Int.max)"] {
                try await expect(2, "needs a size such as", from: always, rule, size)
            }
        }
        try await expect(1, atLaunch, from: always, "--no-window", Fixture.small)
        try await expect(1, again, from: onReopening, "--no-window", Fixture.small)
        try await expect(0, accepted, from: never, "--no-window", Fixture.small)
        try await expect(0, accepted, from: always, "--window", Fixture.small)
        try await expect(1, "opened no window of at least 360 by 64", from: never, "--window", Fixture.small)
        try await expect(1, "opened no window of at least 2000 by 2000", from: always, "--window", Fixture.large)
        // The check has just accepted both apps, so what fails it here is the missing list.
        for (fixture, rule) in [(never, "--no-window"), (always, "--window")] {
            try await expect(1, "got no window list", from: fixture, rule, Fixture.small, "--without-window-list")
        }
        try await interrupt(never)
        // While no other app of the control's runs: they share an identifier, and macOS could take one for another.
        try await leaveAlone(fixtures.onlyOneCopy, sparing: reader)

        // A second copy runs, as a person's installed app does while a newly built one is checked. The check must still
        // reach the copy it launched, and leave this one alone.
        let other = fixtures.elsewhere
        try await succeed("/usr/bin/open", "-g", "-n", other.app.path)
        let otherCopy = try await waitForCopy(of: other)
        print("Another copy is running, as process \(otherCopy.process).")
        try await expect(0, accepted, from: never, "--no-window", Fixture.small)
        try await expect(1, again, from: onReopening, "--no-window", Fixture.small)
        try await expect(1, atLaunch, from: always, "--no-window", Fixture.small)
        try await expect(0, accepted, from: always, "--window", Fixture.small)
        guard try own.isOnlyCopy(otherCopy) else {
            throw Failure("Nothing shows that the other copy, process \(otherCopy.process), is still running and is "
                          + "the only one. The check must leave it running.")
        }
        // Now that copy ends, and the program that only reads its executable must not end with it.
        try await own.endCopies(of: other.executable.path, sparing: reader)
        print("The other copy ended, and the program that only read its executable still ran.")
    }

    /// Requires the check to exit with this status and to say this about an app, and then to have left no copy of it.
    private func expect(_ status: Int32, _ words: String, from fixture: Fixture, _ rule: String...,
                        identifier: String = Fixture.identifier) async throws {
        let result = try await ToolSupport.run(check, [fixture.app.path, "--identifier", identifier] + rule)
        let asked = "\(fixture.name) \(rule.joined(separator: " "))"
        try Task.checkCancellation()
        guard result.status == status, result.output.contains(words) else {
            throw Failure("\(asked): expected status \(status) and \"\(words)\", but got status \(result.status) and: "
                          + result.output)
        }
        try await expectNoCopy(of: fixture)
        print("\(status == 0 ? "Accepted" : "Rejected"), as it should be: \(asked): \(result.output)", terminator: "")
    }

    /// Checks an app that allows only one copy, while a copy of it runs, and then ends that copy. What macOS does with
    /// such a launch is its own choice, so any answer from the check will do, as long as it leaves that copy running
    /// and no other.
    private func leaveAlone(_ fixture: Fixture, sparing reader: OwnProcess) async throws {
        try await succeed("/usr/bin/open", "-g", fixture.app.path)
        let copy = try await waitForCopy(of: fixture)
        let arguments = [fixture.app.path, "--identifier", Fixture.identifier, "--no-window", Fixture.small]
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
        let arguments = [fixture.app.path, "--identifier", Fixture.identifier, "--no-window", Fixture.small]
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
        let always = try await make("WindowAlways", window: "launch")
        let onReopening = try await make("WindowOnReopening", window: "reopen")
        let never = try await make("NoWindow", window: nil)
        let onlyOneCopy = try await make("OnlyOneCopy", window: nil, allowsOneCopy: true)
        let another = folder.appending(path: "Elsewhere")
        try FileManager.default.createDirectory(at: another, withIntermediateDirectories: false)
        let elsewhere = Fixture(app: another.appending(path: never.app.lastPathComponent))
        try FileManager.default.copyItem(at: never.app, to: elsewhere.app)
        return Fixtures(always: always, onReopening: onReopening, never: never, onlyOneCopy: onlyOneCopy,
                        elsewhere: elsewhere)
    }

    /// Makes an app from the fixture program, with an ad hoc signature.
    private func make(_ name: String, window: String?, allowsOneCopy: Bool = false) async throws -> Fixture {
        let fixture = Fixture(app: folder.appending(path: "\(name).app"))
        try FileManager.default.createDirectory(at: fixture.executable.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixtureProgram, to: fixture.executable)
        var info: [String: Any] = ["CFBundleExecutable": name, "CFBundleIdentifier": Fixture.identifier,
                                   "CFBundlePackageType": "APPL"]
        info["LaunchFixtureWindow"] = window
        info["LSMultipleInstancesProhibited"] = allowsOneCopy
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: fixture.app.appending(path: "Contents/Info.plist"))
        try await succeed("/usr/bin/codesign", "--sign", "-", "--force", fixture.app.path)
        return fixture
    }

    private func succeed(_ program: String, _ arguments: String...) async throws {
        let result = try await ToolSupport.run(URL(filePath: program), arguments)
        guard result.status == 0 else {
            throw Failure("\(program) ended with status \(result.status): \(result.output)")
        }
    }
}

guard CommandLine.arguments.count == 1 else { fail("Usage: check-launch-control", status: 2) }
guard let programs = Bundle.main.executableURL?.deletingLastPathComponent() else { fail("Where am I?") }
let check = programs.appending(path: "check-launch"), fixtureProgram = programs.appending(path: "LaunchFixture")
for program in [check, fixtureProgram] where !FileManager.default.isExecutableFile(atPath: program.path) {
    fail("\(program.path) is missing. Build the whole package first, with swift build.")
}
await runUntilInterrupted {
    do {
        try await withTemporaryFolder("check-launch-control") { folder in
            try await Control(check: check, fixtureProgram: fixtureProgram, folder: folder).run()
        }
        print("The control passed.")
        return 0
    } catch {
        complain(error is CancellationError ? "The control was interrupted." : "The control failed. \(error)")
        return 1
    }
}
