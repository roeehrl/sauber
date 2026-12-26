import Foundation

/// What the `sauber` command was asked to do.
public enum CLICommand: Sendable, Equatable {
    /// How `sauber clean` was told to go about it.
    public enum CleanMode: Sendable, Equatable {
        /// Neither `--dry-run` nor `--yes`: say what clean does and change nothing.
        case explain
        /// Show what would be removed. Changes nothing.
        case dryRun
        /// Remove it.
        case yes
    }

    case scan(json: Bool, scheduled: Bool)
    case clean(mode: CleanMode, json: Bool)
    /// `sauber update …`: the arguments after "update", handed on as they are.
    case update(arguments: [String])
    /// `sauber mcp`: the connection of an agent's client to the app.
    case mcp
    case version
    /// `sauber help` or `sauber help scan`.
    case help(topic: String?)
}

/// A command line `sauber` cannot follow: what is wrong, and the usage line to show with it.
public struct CLIUsageError: Error, Sendable, Equatable, CustomStringConvertible {
    public var message: String
    public var usage: String

    public init(_ message: String, usage: String) {
        self.message = message
        self.usage = usage
    }

    public var description: String { "\(message)\n\(usage)" }
}

/// How `sauber` ends.
public enum CLIExit: Int32, Sendable {
    /// Done.
    case ok = 0
    /// It ran, but something could not be done: a path could not be removed, a result could
    /// not be saved.
    case failed = 1
    /// The command line was wrong.
    case usage = 2
    /// `sauber clean` without `--dry-run` or `--yes`: nothing was removed.
    case notConfirmed = 3
    /// Stopped with Control-C, as shells number it.
    case interrupted = 130
}

/// Reads the arguments of the `sauber` command. Anything it does not know is an error:
/// a mistyped flag must never be taken for "go ahead".
public enum CLIParser {
    public static let commands = ["scan", "clean", "update", "mcp", "version", "help"]

    public static let usage = "usage: sauber <scan|clean|update|mcp|version|help> [options]"

    /// The usage line of one command.
    public static func usage(of command: String) -> String {
        switch command {
        case "scan": "usage: sauber scan [--json] [--scheduled]"
        case "clean": "usage: sauber clean (--dry-run | --yes) [--json]"
        case "update": "usage: sauber update [--check] [--yes] [--json]"
        case "mcp": "usage: sauber mcp"
        case "version": "usage: sauber version"
        case "help": "usage: sauber help [scan|clean|update|mcp|version]"
        default: usage
        }
    }

    /// `arguments` are the words after the program's name.
    public static func parse(_ arguments: [String]) throws(CLIUsageError) -> CLICommand {
        guard let first = arguments.first else { return .help(topic: nil) }
        let rest = Array(arguments.dropFirst())

        switch first {
        case "-h", "--help":
            return .help(topic: nil)
        case "-V", "--version":
            try nothingMore(rest, command: "version")
            return .version
        case "version":
            if wantsHelp(rest) { return .help(topic: "version") }
            try nothingMore(rest, command: "version")
            return .version
        case "help":
            guard let topic = rest.first else { return .help(topic: nil) }
            guard rest.count == 1 else {
                throw CLIUsageError("unexpected argument \"\(rest[1])\"", usage: usage(of: "help"))
            }
            guard commands.contains(topic) else {
                throw CLIUsageError("there is no command \"\(topic)\"", usage: usage(of: "help"))
            }
            return .help(topic: topic)
        case "scan":
            if wantsHelp(rest) { return .help(topic: "scan") }
            var json = false, scheduled = false
            for word in rest {
                switch word {
                case "--json": json = true
                case "--scheduled": scheduled = true
                default: throw unknown(word, command: "scan")
                }
            }
            return .scan(json: json, scheduled: scheduled)
        case "clean":
            if wantsHelp(rest) { return .help(topic: "clean") }
            var json = false, dryRun = false, yes = false
            for word in rest {
                switch word {
                case "--json": json = true
                case "--dry-run": dryRun = true
                case "--yes": yes = true
                default: throw unknown(word, command: "clean")
                }
            }
            if dryRun, yes {
                throw CLIUsageError("--dry-run and --yes cannot be used together", usage: usage(of: "clean"))
            }
            return .clean(mode: yes ? .yes : dryRun ? .dryRun : .explain, json: json)
        case "update":
            // `sauber update` reads its own options.
            return .update(arguments: rest)
        case "mcp":
            if wantsHelp(rest) { return .help(topic: "mcp") }
            try nothingMore(rest, command: "mcp")
            return .mcp
        default:
            if first.hasPrefix("-") {
                throw CLIUsageError("unknown option \"\(first)\"", usage: usage)
            }
            throw CLIUsageError("unknown command \"\(first)\"", usage: usage)
        }
    }

    private static func wantsHelp(_ words: [String]) -> Bool {
        words.contains("--help") || words.contains("-h")
    }

    private static func nothingMore(_ words: [String], command: String) throws(CLIUsageError) {
        if let extra = words.first { throw unknown(extra, command: command) }
    }

    private static func unknown(_ word: String, command: String) -> CLIUsageError {
        let what = word.hasPrefix("-") ? "unknown option" : "unexpected argument"
        return CLIUsageError("\(what) \"\(word)\"", usage: usage(of: command))
    }
}

/// The words `sauber help` prints.
public enum CLIHelp {
    public static func text(topic: String? = nil, version: String = AppInfo.version) -> String {
        switch topic {
        case "scan":
            """
            \(CLIParser.usage(of: "scan"))

            Looks at the startup disk and reports what is safe to clear, what is worth a
            look, and what else Sauber checks. Scanning only reads; it changes nothing.

              --json        Print the result as JSON instead of a table.
              --scheduled   For the weekly scan: also saves the result, records it in the
                            activity log and posts a notification when there is something
                            to say. Cleans afterwards only if Settings, Schedule says so.
            """
        case "clean":
            """
            \(CLIParser.usage(of: "clean"))

            Removes what a scan selects without being asked in System Junk and Developer:
            data that an app, a build or a download recreates. Nothing that holds data is
            ever selected. Caches are deleted, or moved to the Trash if Settings says so.
            What an open app or a running program uses is left alone. Every path and size
            is written to the log.

              --dry-run     Show what would be removed and how much it frees. Changes nothing.
              --yes         Remove it.
              --json        Print the result as JSON instead of a table.

            Without --dry-run or --yes nothing is removed.
            """
        case "update":
            """
            \(CLIParser.usage(of: "update"))

            Checks GitHub for a newer Sauber and installs it after verifying it.

              --check       Only say whether a newer version exists.
              --yes         Install without asking.
              --json        Print what the check found as JSON. Installs nothing.
            """
        case "mcp":
            """
            \(CLIParser.usage(of: "mcp"))

            Lets an agent use Sauber. The agent's client starts this and talks to it over
            standard input and output, in the Model Context Protocol. Sauber opens in the
            background if it is closed. Settings, Agents in the app connects clients, and
            turns this off.
            """
        case "version":
            """
            \(CLIParser.usage(of: "version"))

            Prints the version of Sauber this command belongs to.
            """
        case "help":
            """
            \(CLIParser.usage(of: "help"))

            Explains a command. Without one, lists the commands and the exit statuses.
            """
        default:
            """
            sauber \(version): Sauber from the command line

            \(CLIParser.usage)

            Commands:
              scan [--json] [--scheduled]         Look at the disk and report. Changes nothing.
              clean --dry-run [--json]            Show what a clean would remove. Changes nothing.
              clean --yes [--json]                Remove what is selected by default in System Junk
                                                  and Developer.
              update [--check] [--yes] [--json]   Check for a newer version and install it.
              mcp                                 Connect an agent to the app. Started by the agent.
              version                             Print the version.
              help [command]                      Explain a command.

            Exit status:
              0   done
              1   something could not be done
              2   the command line was wrong
              3   clean was given neither --dry-run nor --yes, so nothing was removed
              130 stopped with Control-C
            """
        }
    }
}
