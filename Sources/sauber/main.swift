import Foundation
import SauberCore

// The `sauber` command. Everything it does is in SauberCore/CLI, where it is tested; this
// file only hands over the arguments and passes the exit status back to the shell.
//
//   sauber scan [--json] [--scheduled]
//   sauber clean (--dry-run | --yes) [--json]
//   sauber update [--check] [--yes] [--json]
//   sauber version
//   sauber help [command]

let arguments = Array(CommandLine.arguments.dropFirst())
let cli = SauberCLI(context: .live(helper: HelperFactory.make()))
let work = Task { await cli.run(arguments) }

// Control-C, or macOS ending the session, stops a scan or a clean after the item it is on,
// so that what was removed up to then is still written to the log. A second one ends the
// program on the spot. `sauber update` asks a question and is left to end as usual.
var signals: [any DispatchSourceSignal] = []
if let command = arguments.first, ["scan", "clean"].contains(command) {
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
        signals.append(source)
    }
}

let status = await work.value
exit(status)
