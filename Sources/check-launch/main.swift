// Checks that a built Mac app really opens. See `Options.usage` and README.md.
//
// Exits 0 when the app followed its window rule and then quit, 1 when it didn't, and 2 for a mistake in the command.
import LaunchChecking
import ToolSupport

let options: Options
do { options = try Options(Array(CommandLine.arguments.dropFirst())) } catch {
    fail("\(error)\n\(Options.usage)", status: 2)
}
let desktop = MacDesktop(listsWindows: !options.withoutWindowList)
let check = LaunchCheck(options, desktop: desktop, clock: ContinuousClock())
await runUntilInterrupted {
    do {
        print(try await check.run())
        return 0
    } catch {
        complain(explain(error))
        return 1
    }
}
