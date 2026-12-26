import Foundation
import Testing
@testable import SauberCore

@Suite struct CLIParserTests {
    private func parse(_ words: String...) throws -> CLICommand {
        try CLIParser.parse(words)
    }

    /// The error a command line is turned down with.
    private func refusal(_ words: String...) -> CLIUsageError? {
        do {
            _ = try CLIParser.parse(words)
            return nil
        } catch {
            return error
        }
    }

    @Test func noArgumentsAsksForHelp() throws {
        #expect(try parse() == .help(topic: nil))
        #expect(try parse("--help") == .help(topic: nil))
        #expect(try parse("-h") == .help(topic: nil))
        #expect(try parse("help") == .help(topic: nil))
    }

    @Test func scanTakesItsTwoFlagsInAnyOrder() throws {
        #expect(try parse("scan") == .scan(json: false, scheduled: false))
        #expect(try parse("scan", "--json") == .scan(json: true, scheduled: false))
        #expect(try parse("scan", "--scheduled") == .scan(json: false, scheduled: true))
        #expect(try parse("scan", "--scheduled", "--json") == .scan(json: true, scheduled: true))
        #expect(try parse("scan", "--json", "--json") == .scan(json: true, scheduled: false))
    }

    @Test func cleanNeedsToBeToldHow() throws {
        #expect(try parse("clean") == .clean(mode: .explain, json: false))
        #expect(try parse("clean", "--json") == .clean(mode: .explain, json: true))
        #expect(try parse("clean", "--dry-run") == .clean(mode: .dryRun, json: false))
        #expect(try parse("clean", "--dry-run", "--json") == .clean(mode: .dryRun, json: true))
        #expect(try parse("clean", "--yes") == .clean(mode: .yes, json: false))
        #expect(try parse("clean", "--json", "--yes") == .clean(mode: .yes, json: true))
    }

    @Test func dryRunAndYesTogetherIsAnError() {
        let error = refusal("clean", "--dry-run", "--yes")
        #expect(error?.message == "--dry-run and --yes cannot be used together")
        #expect(error?.usage == "usage: sauber clean (--dry-run | --yes) [--json]")
    }

    @Test func unknownFlagsAreErrorsWithTheCommandsUsageLine() {
        let scan = refusal("scan", "--jsno")
        #expect(scan?.message == "unknown option \"--jsno\"")
        #expect(scan?.usage == "usage: sauber scan [--json] [--scheduled]")

        // A mistyped --yes must never be read as a go-ahead, and neither must -y or "yes".
        for word in ["--yse", "-y", "yes", "--force", "--dry_run", "-n", "--yes=true"] {
            let clean = refusal("clean", word)
            #expect(clean != nil, "clean \(word) must be refused")
            #expect(clean?.usage == CLIParser.usage(of: "clean"))
        }
        #expect(refusal("clean", "--yes", "--everything") != nil)
        #expect(refusal("clean", "yes")?.message == "unexpected argument \"yes\"")

        #expect(refusal("version", "--json")?.usage == "usage: sauber version")
        #expect(refusal("--version", "extra") != nil)
    }

    @Test func unknownCommandsAreErrorsWithTheGeneralUsageLine() {
        let error = refusal("purge")
        #expect(error?.message == "unknown command \"purge\"")
        #expect(error?.usage == CLIParser.usage)
        #expect(refusal("--frobnicate")?.message == "unknown option \"--frobnicate\"")
        #expect(refusal("")?.message == "unknown command \"\"")
        // Commands are spelled exactly.
        #expect(refusal("Scan") != nil)
        #expect(refusal("clean-all") != nil)
    }

    @Test func updateHandsItsArgumentsOnUntouched() throws {
        #expect(try parse("update") == .update(arguments: []))
        #expect(try parse("update", "--check", "--json") == .update(arguments: ["--check", "--json"]))
        #expect(try parse("update", "--anything", "at all") == .update(arguments: ["--anything", "at all"]))
    }

    @Test func versionAndHelp() throws {
        #expect(try parse("version") == .version)
        #expect(try parse("--version") == .version)
        #expect(try parse("-V") == .version)
        #expect(try parse("help", "scan") == .help(topic: "scan"))
        #expect(try parse("help", "clean") == .help(topic: "clean"))
        #expect(try parse("scan", "--help") == .help(topic: "scan"))
        #expect(try parse("clean", "-h") == .help(topic: "clean"))
        // Asking for help wins over everything else on the line: nothing is cleaned.
        #expect(try parse("clean", "--yes", "--help") == .help(topic: "clean"))
        #expect(refusal("help", "purge")?.message == "there is no command \"purge\"")
        #expect(refusal("help", "scan", "clean")?.message == "unexpected argument \"clean\"")
    }

    @Test func everyCommandHasAUsageLineAndHelp() {
        for command in CLIParser.commands {
            #expect(CLIParser.usage(of: command).hasPrefix("usage: sauber \(command)"))
            #expect(CLIHelp.text(topic: command).contains(CLIParser.usage(of: command)))
        }
        let general = CLIHelp.text(version: "1.4.2")
        #expect(general.hasPrefix("sauber 1.4.2"))
        for command in CLIParser.commands {
            #expect(general.contains("  \(command)"))
        }
        #expect(general.contains("Exit status"))
    }

    @Test func exitCodesAreDistinct() {
        #expect(CLIExit.ok.rawValue == 0)
        #expect(CLIExit.failed.rawValue == 1)
        #expect(CLIExit.usage.rawValue == 2)
        #expect(CLIExit.notConfirmed.rawValue == 3)
        #expect(CLIExit.interrupted.rawValue == 130)
    }
}
