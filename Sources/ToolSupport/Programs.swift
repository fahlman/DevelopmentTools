package import Darwin
import Dispatch
package import Foundation

/// How a program that `run` started ended.
package struct Completed: Sendable {
    /// What it wrote to standard output and standard error, together.
    package let output: String
    /// Its exit status or, when a signal ended it, 128 plus the signal's number, as shells report it.
    package let status: Int32
}

/// Runs a program to its end. If the caller is cancelled first, the program gets a SIGTERM, so that it can clean up,
/// and this still waits for it to end.
package func run(_ executable: URL, _ arguments: [String]) async throws -> Completed {
    let process = Process(), pipe = Pipe()
    process.executableURL = executable
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = pipe
    do { try process.run() } catch {
        throw Failure("Could not start \(executable.path): \(error.localizedDescription)")
    }
    // The program has its own copy. This one would keep the read below from ending.
    try? pipe.fileHandleForWriting.close()
    let written = await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            // Reading and waiting both block, so they get a thread of their own.
            DispatchQueue.global().async {
                let written = Result { try pipe.fileHandleForReading.readToEnd() ?? Data() }
                process.waitUntilExit()
                continuation.resume(returning: written)
            }
        }
    } onCancel: {
        process.terminate()
    }
    let signaled = process.terminationReason == .uncaughtSignal
    return Completed(output: String(decoding: try written.get(), as: UTF8.self),
                     status: process.terminationStatus + (signaled ? 128 : 0))
}

/// Every running process, whatever it runs. It throws when it can't have them all, so that nobody takes a process that
/// is missing from the list for one that isn't running.
package func runningProcesses() throws -> Set<pid_t> {
    // Asked for no list, macOS says how much room one needs. Leave more, for processes that start in between.
    var room = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 1_000)
    let count = unsafe proc_listallpids(&room, Int32(room.count * MemoryLayout<pid_t>.stride))
    return try completeList(in: room, count: count)
}

/// The list of processes that macOS wrote at the start of `room`, where `count` is how many it says it wrote. When it
/// fails, that is none. A list that fills the room may have been cut short, so it doesn't count as complete either.
package func completeList(in room: [pid_t], count: Int32) throws -> Set<pid_t> {
    guard count > 0, Int(count) < room.count else {
        throw Failure("macOS gave no complete list of the running processes, so one of them could be missed.")
    }
    return Set(room.prefix(Int(count)))
}

/// A running process, with the path of the file it runs.
package typealias Program = (process: pid_t, path: String)

/// What was running at one moment.
package struct Snapshot: Sendable {
    /// Every process.
    package let processes: Set<pid_t>
    /// Those of them whose file's path could be read. The path is the system's own record. A command line wouldn't do:
    /// it can name a file that the program only reads.
    ///
    /// Left out are processes this account may not look into, and those whose file has been deleted since they started,
    /// as an update does. So a process that is missing here may still be running, and only `processes` shows that one
    /// isn't.
    package let programs: [Program]

    package init(processes: Set<pid_t>, programs: [Program]) {
        self.processes = processes
        self.programs = programs
    }
}

/// What is running now. It throws when `runningProcesses` does.
package func currentSnapshot() throws -> Snapshot {
    let processes = try runningProcesses()
    let programs: [Program] = processes.compactMap { process in
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = unsafe proc_pidpath(process, &path, UInt32(path.count))
        return length > 0 ? (process, String(decoding: path.prefix(Int(length)), as: UTF8.self)) : nil
    }
    return Snapshot(processes: processes, programs: programs)
}
