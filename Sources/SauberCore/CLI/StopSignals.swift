import Darwin
import Foundation

/// Control-C, or macOS ending the session, stops a scan or a clean after the item it is on,
/// so that what was removed up to then is still written to the log. A second signal ends the
/// program on the spot.
///
/// Works for as long as the value is kept.
public final class StopSignals {
    private var sources: [any DispatchSourceSignal] = []

    public init(stopping work: Task<Int32, Never>) {
        for number in [SIGINT, SIGTERM] {
            // A handler that does nothing, not SIG_IGN: the tools a clean starts would inherit
            // that and could no longer be asked to stop.
            signal(number) { _ in }
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler {
                if work.isCancelled { _exit(CLIExit.interrupted.rawValue) }
                work.cancel()
            }
            source.resume()
            sources.append(source)
        }
    }
}
