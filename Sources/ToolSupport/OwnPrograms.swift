package import Darwin

/// One process of a tool's own, as `OwnPrograms` came to know it. Once a look has shown that this process is gone, or
/// that it runs another file, no later process is equal to it, not even one with the same number and the same file.
package struct OwnProcess: Equatable, Sendable {
    package let process: pid_t
    package let path: String
    /// Which one this is of all the processes that the tool has known.
    fileprivate let order: Int
}

/// The programs that a tool has started and has to end again, such as the control's small apps.
///
/// macOS can't always say which file a process runs. So what is remembered of a process and what a look has just shown
/// count for different things. A process that is remembered may still be running until a complete list no longer has
/// it. But only a look that shows its file now proves that it is still running, or allows asking it to end.
///
/// Several tasks can use it at the same time, because each goes only by the look that it has just taken itself.
@MainActor package final class OwnPrograms<Time: Clock<Duration>> {
    /// A process that nothing has shown to have ended.
    private struct Running {
        let program: OwnProcess
        /// Every file that the process with this number has run since the tool came to know it.
        let paths: Set<String>
        /// For a program from elsewhere, whether the very process that the tool started is still running.
        let isAlive: (@MainActor () -> Bool)?
        /// Whether the last look showed it running its file.
        var isSeen = false
    }

    private let folder: String
    private let look: @MainActor () throws -> Snapshot
    private let ask: @MainActor (pid_t) -> Void
    private let clock: Time
    private var running: [pid_t: Running] = [:]
    /// How many processes the tool has known.
    private var known = 0

    /// Every program whose file is in this folder is the tool's own. `look` says what is running, and `ask` asks a
    /// process to end. What asking returned doesn't matter, because only a look shows whether it ended.
    package init(in folder: String, look: @escaping @MainActor () throws -> Snapshot,
                 ask: @escaping @MainActor (pid_t) -> Void, clock: Time) {
        self.folder = folder
        self.look = look
        self.ask = ask
        self.clock = clock
    }

    /// Adds a program that the tool started from a file elsewhere. Only this process of it is the tool's own, and
    /// others may run the same file. So `isAlive` has to ask the object that started it, not go by its number.
    package func add(_ program: Program, isAlive: @escaping @MainActor () -> Bool) -> OwnProcess {
        remember(program, after: [], isAlive: isAlive)
    }

    /// The own processes that a look now shows running this file.
    package func copies(of path: String) throws -> [OwnProcess] {
        try update()
        return running.values.filter { $0.program.path == path && isOwn($0) }.map(\.program)
    }

    /// Whether one look now shows this very process running its file.
    package func isRunning(_ program: OwnProcess) throws -> Bool {
        try update()
        guard let now = running[program.process] else { return false }
        return now.program == program && isOwn(now)
    }

    /// Whether one look now shows this very process running its file, and no other own process may be running it.
    package func isOnlyCopy(_ copy: OwnProcess) throws -> Bool {
        guard try isRunning(copy) else { return false }
        return mayRun({ $0 == copy.path }) == [copy.process]
    }

    /// Requires that the copies of a program have ended by themselves, or do so within 10 seconds.
    package func expectNoCopies(of path: String) async throws {
        try await waitForEnd(asking: false) { $0 == path }
    }

    /// Ends the copies of a program and, once they have ended, requires that `reader` is still running. That is a
    /// program that only reads their file, so ending them mustn't end it too.
    package func endCopies(of path: String, sparing reader: OwnProcess) async throws {
        try await waitForEnd(asking: true) { $0 == path }
        guard try isRunning(reader) else {
            throw Failure("Nothing shows that process \(reader.process), which only read \(path), is still running. It "
                          + "must be left alone when the copies of that program end.")
        }
    }

    /// Does this work and then ends every own program, whatever stopped the work. When the work failed, it throws that
    /// error, and `report` gets anything that is wrong with the clean-up. When it didn't, it throws the latter.
    package func endAll(after work: @MainActor () async throws -> Void, report: (String) -> Void) async throws {
        var problem: (any Error)?
        do { try await work() } catch { problem = error }
        do {
            // A task of its own isn't cancelled with the caller, so an interrupted tool cleans up just as well.
            try await Task { try await self.waitForEnd(asking: true) { _ in true } }.value
        } catch {
            guard problem != nil else { throw error }
            report("\(error)")
        }
        if let problem { throw problem }
    }

    /// Waits until none of the own programs whose path is `chosen` has been running for a whole second, because one
    /// that was just being started may appear only later. Until then it asks them to end, if it is to. It throws when
    /// that can't be confirmed within 10 seconds.
    private func waitForEnd(asking: Bool, of chosen: (String) -> Bool) async throws {
        let deadline = clock.now.advanced(by: .seconds(10))
        // When a look first showed none. A look that shows one again, or that fails, starts this anew.
        var clearSince: Time.Instant?
        while true {
            let started = clock.now
            var isClear = false, failed = false
            do {
                try update()
                isClear = mayRun(chosen).isEmpty
                if asking {
                    for process in running.values where chosen(process.program.path) && isOwn(process) {
                        ask(process.program.process)
                    }
                }
            } catch { failed = true }
            let finished = clock.now

            if !isClear {
                clearSince = nil
            } else if let since = clearSince {
                if started >= since.advanced(by: .seconds(1)), finished <= deadline { return }
            } else {
                clearSince = finished
            }
            guard finished < deadline else {
                throw Failure("Nothing confirmed within 10 seconds that everything has ended. "
                              + describe(isClear: isClear, failed: failed, chosen))
            }
            try await clock.sleep(until: min(finished.advanced(by: .milliseconds(100)), deadline), tolerance: nil)
        }
    }

    /// What the last look showed, for the message that the end isn't confirmed.
    private func describe(isClear: Bool, failed: Bool, _ chosen: (String) -> Bool) -> String {
        if isClear { return "The last look showed none running, but not for a whole second in that time." }
        var sentences = failed ? ["The last look failed, because macOS gave no complete list of what runs."] : []
        let left = mayRun(chosen).map { "process \($0)" }.joined(separator: ", ")
        if !left.isEmpty { sentences.append("Not known to have ended: \(left).") }
        return sentences.joined(separator: " ")
    }

    /// The processes that run such a file, or have run one and aren't known to have ended.
    private func mayRun(_ chosen: (String) -> Bool) -> [pid_t] {
        running.filter { $0.value.paths.contains(where: chosen) }.keys.sorted()
    }

    /// Whether the last look proves that a process is the tool's own. That it was so before isn't enough, because
    /// another program may have its number by now.
    private func isOwn(_ process: Running) -> Bool {
        guard process.isSeen else { return false }
        if let isAlive = process.isAlive { return isAlive() }
        return isInFolder(process.program.path)
    }

    private func isInFolder(_ path: String) -> Bool { path.hasPrefix(folder + "/") }

    /// Looks once and brings `running` up to date.
    private func update() throws {
        let now = try look()
        // Only a list of every process shows that one has ended. That its file can't be read any more doesn't.
        running = running.filter { now.processes.contains($0.key) }
        for process in Array(running.keys) { running[process]?.isSeen = false }
        for program in now.programs {
            let before = running[program.process]
            guard before != nil || isInFolder(program.path) else { continue }
            // With another file than before, it may be another process, so it isn't taken for the same one.
            if before?.program.path != program.path { _ = remember(program, after: before?.paths ?? [], isAlive: nil) }
            running[program.process]?.isSeen = true
        }
    }

    /// Remembers a process as one that the tool didn't know. `earlier` are the files that the process with its number
    /// has run, as long as that isn't known to have ended.
    private func remember(_ program: Program, after earlier: Set<String>,
                          isAlive: (@MainActor () -> Bool)?) -> OwnProcess {
        known += 1
        let new = OwnProcess(process: program.process, path: program.path, order: known)
        running[program.process] = Running(program: new, paths: earlier.union([program.path]), isAlive: isAlive)
        return new
    }
}
