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

let cli = SauberCLI(context: .live(helper: HelperFactory.make()))
let status = await cli.run(Array(CommandLine.arguments.dropFirst()))
exit(status)
