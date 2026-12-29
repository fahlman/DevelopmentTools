import Darwin
import Dispatch

/// Runs a tool's work and exits with the status it returns.
///
/// Control-C, SIGTERM and SIGHUP, which a closed terminal window sends, cancel the work instead of ending the tool at
/// once, so that it can clean up. The tool then ends by the first of these signals it observed, as its caller expects.
/// A signal that the caller had the tool ignore, as `nohup` does with SIGHUP, stays ignored.
package func runUntilInterrupted(_ work: @escaping @MainActor @Sendable () async -> Int32) async -> Never {
    let (signals, arrivals) = AsyncStream.makeStream(of: Int32.self)
    var sources: [any DispatchSourceSignal] = []
    for number in [SIGINT, SIGTERM, SIGHUP] where !isIgnored(number) {
        let source = DispatchSource.makeSignalSource(signal: number)
        source.setEventHandler { arrivals.yield(number) }
        // Until the source is registered, the signal keeps its usual action and ends the tool, which has started
        // nothing yet. After that the source reports it, so no signal falls between the two.
        await withCheckedContinuation { registered in
            source.setRegistrationHandler { registered.resume() }
            source.activate()
        }
        signal(number, SIG_IGN)
        sources.append(source)
    }
    let task = Task { await work() }
    let interruption = Task { () -> Int32? in
        for await number in signals {
            task.cancel()
            return number
        }
        return nil
    }
    let status = await task.value
    for source in sources { source.cancel() }
    arrivals.finish()
    if let number = await interruption.value {
        signal(number, SIG_DFL)
        raise(number)
    }
    exit(status)
}

private func isIgnored(_ number: Int32) -> Bool {
    var action = sigaction()
    guard unsafe sigaction(number, nil, &action) == 0 else { return false }
    return unsafe unsafeBitCast(action.__sigaction_u.__sa_handler, to: Int.self)
        == unsafeBitCast(SIG_IGN, to: Int.self)
}
