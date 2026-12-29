import Foundation
import SauberCore

// Before anything else: started by an Intel program, go on as Apple silicon code.
NativeCode.switchIfTranslated()
NativeCode.forgetSwitch()

// The `sauber` command. Everything it does is in SauberCore/CLI, where it is tested; this
// file only hands over the arguments and passes the exit status back to the shell.
//
//   sauber scan [--json] [--scheduled]
//   sauber clean (--dry-run | --yes) [--json]
//   sauber update [--check] [--yes] [--json]
//   sauber mcp
//   sauber version
//   sauber help [command]

let arguments = Array(CommandLine.arguments.dropFirst())
let cli = SauberCLI(context: .commandLine(helper: HelperFactory.make()))
let work = Task { await cli.run(arguments) }

// `sauber update` asks a question and is left to end as usual.
let stopsInOrder = ["scan", "clean"].contains(arguments.first ?? "")
let signals = stopsInOrder ? StopSignals(stopping: work) : nil

let status = await work.value
withExtendedLifetime(signals) {}
exit(status)
