import Darwin
import Foundation
import Testing
import ToolSupport

@Suite("Tool support")
struct ToolSupportTests {
    private let shell = URL(filePath: "/bin/sh")

    @Test("A program's output, errors and exit status come back")
    func output() async throws {
        let result = try await run(shell, ["-c", "echo out; echo problem >&2; exit 3"])
        #expect(result.output == "out\nproblem\n" && result.status == 3)
    }

    @Test("More output than a pipe holds doesn't stop a program")
    func longOutput() async throws {
        let result = try await run(shell, ["-c", "/usr/bin/yes | /usr/bin/head -c 1000000"])
        #expect(result.output.utf8.count == 1_000_000 && result.status == 0)
    }

    @Test("A program that a signal ended has the status shells give it")
    func signaled() async throws {
        #expect(try await run(shell, ["-c", "kill -KILL $$"]).status == 128 + SIGKILL)
    }

    @Test("A program that can't be started is a failure that names it")
    func missing() async {
        let error = await #expect(throws: Failure.self) { try await run(URL(filePath: "/no/such/program"), []) }
        #expect(error?.description.hasPrefix("Could not start /no/such/program: ") == true)
    }

    @Test("Cancelling asks the program to end and waits until it has cleaned up")
    func cancelled() async throws {
        try await withTemporaryFolder("tool-support-tests") { folder in
            let ready = folder.appending(path: "ready")
            // The program says it is ready once it handles the signal, and then waits for a sleep it can end.
            let script = "trap 'kill $!; echo cleaned up; exit 7' TERM; sleep 60 & : > \"$1\"; wait"
            let running = Task { try await run(shell, ["-c", script, "sh", ready.path]) }
            // One that fails before then never says so. The wait ends all the same, and the result shows what happened.
            let deadline = ContinuousClock.now + .seconds(10)
            while !FileManager.default.fileExists(atPath: ready.path), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            let isReady = FileManager.default.fileExists(atPath: ready.path)
            running.cancel()
            let result = try await running.value
            try #require(isReady, "The program wasn't ready when it was cancelled. \(result)")
            #expect(result.output == "cleaned up\n" && result.status == 7, "\(result)")
        }
    }

    @Test("A temporary folder is private, has its real path and is gone afterwards, even after a failure")
    func temporaryFolder() async throws {
        let folder = try await withTemporaryFolder("tool-support-tests") { folder in
            let attributes = try FileManager.default.attributesOfItem(atPath: folder.path)
            #expect(attributes[.posixPermissions] as? Int == 0o700)
            #expect(folder.path.hasPrefix("/private/var/") && folder.lastPathComponent.hasPrefix("tool-support-tests."))
            try Data("text".utf8).write(to: folder.appending(path: "file"))
            return folder
        }
        #expect(!FileManager.default.fileExists(atPath: folder.path))

        var failed: URL?
        await #expect(throws: Failure("on purpose")) {
            try await withTemporaryFolder("tool-support-tests") { folder in
                failed = folder
                throw Failure("on purpose")
            }
        }
        let removed = try #require(failed)
        #expect(!FileManager.default.fileExists(atPath: removed.path))
    }

    @Test("A list of processes that failed, or that may have been cut short, isn't taken for a complete one")
    func processList() throws {
        let complete = try completeList(in: [1, 20, 300, 0], count: 3)
        #expect(complete == [1, 20, 300])
        #expect(throws: Failure.self) { try completeList(in: [1, 20, 300], count: 3) }
        #expect(throws: Failure.self) { try completeList(in: [0, 0, 0], count: 0) }
        #expect(throws: Failure.self) { try completeList(in: [0, 0, 0], count: -1) }
    }

    @Test("A running program is known by the file it runs, not by a file it reads")
    func programs() async throws {
        let own = try #require(try currentSnapshot().programs.first { $0.process == getpid() }?.path)
        #expect(FileManager.default.isExecutableFile(atPath: own))
        let reader = Process()
        reader.executableURL = URL(filePath: "/usr/bin/tail")
        reader.arguments = ["-f", own]
        reader.standardOutput = FileHandle.nullDevice
        try reader.run()
        defer { reader.terminate() }
        let programs = try currentSnapshot().programs
        #expect(programs.first { $0.process == reader.processIdentifier }?.path == "/usr/bin/tail")
    }

    @Test("A process whose file has been deleted is still a running process")
    func deletedProgram() async throws {
        try await withTemporaryFolder("tool-support-tests") { folder in
            // A script's process runs the shell, so this needs a program file of its own.
            let source = folder.appending(path: "wait.c"), program = folder.appending(path: "wait")
            let text = "#include <unistd.h>\nint main(void) { char c; return (int)read(0, &c, 1); }\n"
            try Data(text.utf8).write(to: source)
            let built = try await run(URL(filePath: "/usr/bin/xcrun"), ["clang", source.path, "-o", program.path])
            try #require(built.status == 0, "\(built.output)")
            let waiting = Process(), input = Pipe()
            waiting.executableURL = program
            waiting.standardInput = input
            try waiting.run()
            defer { try? input.fileHandleForWriting.close() }
            try FileManager.default.removeItem(at: program)
            let now = try currentSnapshot()
            #expect(now.processes.contains(waiting.processIdentifier))
            #expect(!now.programs.contains { $0.process == waiting.processIdentifier })
        }
    }
}
