import Foundation
import Testing
@testable import SauberCore

@Suite struct StartupTextTests {
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        var c = DateComponents()
        c.year = year
        c.month = month
        c.day = day
        c.hour = hour
        return Calendar(identifier: .gregorian).date(from: c)!
    }

    @Test func datesReadAsInTheMockup() {
        let now = date(2026, 12, 26)
        #expect(StartupText.added(date(2026, 12, 12), now: now) == "12 Dec")
        #expect(StartupText.added(date(2025, 3, 14), now: now) == "Mar 2025")
        #expect(StartupText.added(nil, now: now) == "Unknown")
        #expect(StartupText.addedInFull(date(2026, 12, 12)) == "12 Dec 2026")
    }

    @Test func agesAreSpelledOut() {
        let now = date(2026, 12, 26)
        #expect(StartupText.age(date(2026, 12, 26, 8), now: now) == "today")
        #expect(StartupText.age(date(2026, 12, 25), now: now) == "yesterday")
        #expect(StartupText.age(date(2026, 12, 23), now: now) == "three days ago")
        #expect(StartupText.age(date(2026, 12, 19), now: now) == "a week ago")
        #expect(StartupText.age(date(2026, 12, 12), now: now) == "two weeks ago")
        #expect(StartupText.age(date(2026, 11, 20), now: now) == "a month ago")
        #expect(StartupText.age(date(2026, 6, 26), now: now) == "six months ago")
        #expect(StartupText.age(date(2025, 3, 14), now: now) == "a year ago")
        #expect(StartupText.age(date(2023, 1, 1), now: now) == "three years ago")
        #expect(StartupText.age(nil, now: now) == nil)
        #expect(StartupText.age(date(2027, 1, 5), now: now) == nil)
    }

    @Test func lastExitSaysWhatLaunchdKnows() {
        let now = date(2026, 12, 26)
        var item = StartupItem(id: "a", label: "a", name: "a", vendor: "", kind: .launchAgent, source: .userAgents)
        #expect(StartupText.lastExit(item, now: now) == nil)
        item.lastExit = StartupExit(code: 0)
        #expect(StartupText.lastExit(item, now: now) == "0")
        item.lastExit = StartupExit(code: 0, date: now.addingTimeInterval(-14 * 60))
        #expect(StartupText.lastExit(item, now: now) == "0, 14 minutes ago")
        item.lastExit = StartupExit(code: -15)
        #expect(StartupText.lastExit(item, now: now) == "Stopped by signal 15")
        #expect(StartupText.state(item, now: now)?.label == "Last exit")
        item.isRunning = true
        #expect(StartupText.state(item, now: now)?.label == "Status")
        #expect(StartupText.state(item, now: now)?.value == "Running now")
    }

    @Test func commandsShowHomeAsATilde() {
        #expect(StartupText.command(program: "/bin/zsh", arguments: ["/Users/you/bin/backup-sync.sh"], home: "/Users/you")
            == "/bin/zsh ~/bin/backup-sync.sh")
        #expect(StartupText.command(program: nil, arguments: ["x"], home: "/Users/you") == "")
        #expect(StartupText.tilde("/Users/yours/file", home: "/Users/you") == "/Users/yours/file")
        // A home folder inside a quoted shell command is shortened too, but only where it starts a path.
        #expect(StartupText.command(program: "/bin/sh", arguments: ["-c", "exec '/Users/you/.local/bin/tool' serve"], home: "/Users/you")
            == "/bin/sh -c exec '~/.local/bin/tool' serve")
        #expect(StartupText.tildeInside("/Volumes/Backup/Users/you/file", home: "/Users/you") == "/Volumes/Backup/Users/you/file")
        #expect(StartupText.tildeInside("--home=/Users/you", home: "/Users/you") == "--home=~")
        #expect(StartupText.tildeInside("/Users/yours/file", home: "/Users/you") == "/Users/yours/file")
        let long = StartupText.command(program: "/bin/tool", arguments: [String(repeating: "x", count: 400)], home: "/Users/you")
        #expect(long.count == 240)
        #expect(long.hasSuffix("…"))
    }

    @Test func labelsBecomeNames() {
        #expect(StartupText.name(fromLabel: "local.backup-sync") == "backup-sync")
        #expect(StartupText.name(fromLabel: "com.seatwatch.app") == "seatwatch")
        #expect(StartupText.name(fromLabel: "com.tailscale.tailscaled") == "tailscaled")
        #expect(StartupText.name(fromLabel: "io.github.someone.hopsesh.serve") == "hopsesh serve")
        #expect(StartupText.name(fromLabel: "dev.codonic.oarbank.oarbankd.update") == "oarbankd update")
        #expect(StartupText.name(fromLabel: "plainlabel") == "plainlabel")
    }

    @Test func monogramsFollowTheWords() {
        #expect(StartupText.monogram("Stats") == "St")
        #expect(StartupText.monogram("Seat Planner Helper") == "Sp")
        #expect(StartupText.monogram("Google Updater") == "Gu")
        #expect(StartupText.monogram("backup-sync") == "bs")
        #expect(StartupText.monogram("WhatsApp") == "Wa")
        #expect(StartupText.monogram("ChatGPT") == "Cg")
        #expect(StartupText.monogram("postgresql@17") == "po")
        #expect(StartupText.monogram("") == "?")
        #expect((0...3).contains(StartupText.tone("launchAgent:local.backup-sync")))
        #expect(StartupText.tone("launchAgent:local.backup-sync") == StartupText.tone("launchAgent:local.backup-sync"))
    }

    @Test func knownOriginsAreNamed() {
        let brew = KnownStartupOrigin.matching("homebrew.mxcl.postgresql@17")
        #expect(brew?.vendor == "Homebrew service")
        #expect(brew?.name(for: "homebrew.mxcl.postgresql@17") == "postgresql@17")
        let runner = KnownStartupOrigin.matching("actions.runner.owner-repo.mac-1")
        #expect(runner?.vendor == "GitHub")
        #expect(runner?.name(for: "actions.runner.owner-repo.mac-1") == "GitHub Actions runner (mac-1)")
        #expect(KnownStartupOrigin.matching("com.google.GoogleUpdater.wake")?.name(for: "com.google.GoogleUpdater.wake") == "Google Updater")
        #expect(KnownStartupOrigin.matching("local.backup-sync") == nil)
    }
}

@Suite struct StartupReadTests {
    private let now = Date(timeIntervalSince1970: 1_798_278_000)

    private func facts(_ kind: StartupKind = .launchAgent, _ signing: StartupSigning, label: String = "local.backup-sync",
                       _ change: (inout StartupRead.Facts) -> Void = { _ in }) -> StartupRead.Facts {
        var f = StartupRead.Facts(name: "backup-sync", label: label, kind: kind, signing: signing)
        change(&f)
        return f
    }

    @Test func anUnsignedScriptOnATimerReadsAsInTheMockup() {
        let text = StartupRead.text(facts(.launchAgent, .unsigned) {
            $0.isScript = true
            $0.hasTimer = true
            $0.isNew = true
            $0.canRemove = true
            $0.added = self.now.addingTimeInterval(-14 * 86_400)
        }, now: now)
        #expect(text == "A script on a timer, added two weeks ago. Unsigned is normal for something you wrote yourself. If you do not recognise it, turn it off and look at the script before removing it.")
    }

    @Test func removalIsOnlySuggestedWhereItIsOffered() {
        let shared = StartupRead.text(facts(.launchAgent, .unsigned) { $0.isScript = true }, now: now)
        #expect(shared.hasSuffix("turn it off and look at the script."))
        #expect(!shared.contains("removing"))
        let daemon = StartupRead.text(facts(.launchDaemon, .unsigned) { $0.isScript = true }, now: now)
        #expect(daemon.hasPrefix("A script that runs at startup, run as root."))
    }

    @Test func aMissingProgramIsSafeToRemove() {
        let text = StartupRead.text(facts(.launchAgent, .missing) { $0.canRemove = true }, now: now)
        #expect(text.contains("no longer on this Mac"))
        #expect(text.hasSuffix("It is safe to remove."))
        let daemon = StartupRead.text(facts(.launchDaemon, .missing) { $0.control = .helper }, now: now)
        #expect(daemon.hasSuffix("You can turn it off."))
    }

    @Test func applesItemsAreLeftAlone() {
        let text = StartupRead.text(facts(.launchAgent, .apple, label: "com.apple.something") { $0.control = .locked }, now: now)
        #expect(text == "Part of macOS, signed by Apple. Sauber leaves Apple's items alone.")
    }

    @Test func anAppleNameWithoutApplesSignatureIsCalledOut() {
        let text = StartupRead.text(facts(.launchAgent, .unsigned, label: "com.apple.updater") { $0.isScript = true }, now: now)
        #expect(text.contains("Apple did not sign what it runs"))
        let unknown = StartupRead.text(facts(.launchAgent, .unknown, label: "com.apple.updater"), now: now)
        #expect(unknown.contains("is left alone"))
    }

    @Test func saubersOwnItemsSaySo() {
        let text = StartupRead.text(facts(.launchAgent, .unsigned, label: AppInfo.scheduleLabel) { $0.isSaubers = true }, now: now)
        #expect(text.hasPrefix("This belongs to Sauber."))
    }

    @Test func aSignedNewcomerNamesItsDeveloper() {
        let text = StartupRead.text(
            facts(.launchDaemon, .developer(name: "Northfield Software", team: "8N4F2KQ7LD"), label: "com.northfield.helper") {
                $0.isNew = true
                $0.control = .helper
            }, now: now)
        #expect(text.hasPrefix("New since the last scan. It is signed by Northfield Software"))
        #expect(text.contains("It runs as root."))
    }

    @Test func knownOriginsAndLoginItemsHaveTheirOwnWords() {
        let brew = StartupRead.text(facts(.launchAgent, .adHoc, label: "homebrew.mxcl.redis") {
            $0.known = KnownStartupOrigin.matching("homebrew.mxcl.redis")
        }, now: now)
        #expect(brew.hasPrefix("A service you started with Homebrew."))

        var login = StartupRead.Facts(name: "Stats", label: "eu.exelban.Stats", kind: .loginItem,
                                      signing: .developer(name: "Serhiy Mytrovtsiy", team: nil))
        login.control = .systemSettings
        #expect(StartupRead.text(login, now: now)
            == "Stats opens when you log in. It is signed by Serhiy Mytrovtsiy. Turn it off in System Settings if you would rather open it yourself.")
        login.isOn = false
        #expect(StartupRead.text(login, now: now).contains("is turned off"))
        // A name that ends in a full stop does not get a second one.
        login.signing = .developer(name: "WhatsApp Inc.", team: nil)
        #expect(StartupRead.text(login, now: now).hasSuffix("It is signed by WhatsApp Inc."))
        #expect(!StartupRead.text(login, now: now).contains(".."))
    }
}

@Suite struct StartupMemoryTests {
    private let start = Date(timeIntervalSince1970: 1_798_278_000)

    private func file() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("sauber-startup-memory-\(UUID().uuidString)/state/\(StartupMemory.fileName)")
    }

    private func agents(_ labels: String...) -> [(id: String, kind: StartupKind)] {
        labels.map { (StartupItem.makeID(.launchAgent, $0), .launchAgent) }
    }

    @Test func nothingIsNewOnTheFirstScan() {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent().deletingLastPathComponent()) }
        #expect(StartupMemory.note(agents("a", "b"), now: start, file: file).isEmpty)
        #expect(StartupMemory.load(file)?.firstSeen.count == 2)
    }

    @Test func whatWasNotThereBeforeIsNew() {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent().deletingLastPathComponent()) }
        _ = StartupMemory.note(agents("a", "b"), now: start, file: file)
        let later = start.addingTimeInterval(3 * 86_400)
        #expect(StartupMemory.note(agents("a", "b", "c"), now: later, file: file) == ["launchAgent:c"])
    }

    @Test func aSecondScanInTheSameSittingKeepsTheMark() {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent().deletingLastPathComponent()) }
        _ = StartupMemory.note(agents("a"), now: start, file: file)
        let nextDay = start.addingTimeInterval(86_400)
        #expect(StartupMemory.note(agents("a", "c"), now: nextDay, file: file) == ["launchAgent:c"])
        // The app scans again after a clean: the mark must still be there.
        #expect(StartupMemory.note(agents("a", "c"), now: nextDay.addingTimeInterval(600), file: file) == ["launchAgent:c"])
        // A day later it is no longer news.
        #expect(StartupMemory.note(agents("a", "c"), now: nextDay.addingTimeInterval(86_400), file: file).isEmpty)
    }

    @Test func whatOnlyTheWeeklyScanSawIsStillNew() {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent().deletingLastPathComponent()) }
        _ = StartupMemory.note(agents("a"), now: start, file: file)
        let before = StartupMemory.load(file)
        let sunday = start.addingTimeInterval(3 * 86_400)
        #expect(StartupMemory.note(agents("a", "c"), seen: false, now: sunday, file: file) == ["launchAgent:c"])
        #expect(StartupMemory.load(file) == before)
        // The user opens the app the day after, because the notification said "1 new".
        #expect(StartupMemory.note(agents("a", "c"), now: sunday.addingTimeInterval(86_400), file: file) == ["launchAgent:c"])
    }

    @Test func aWeeklyScanThatIsTheFirstScanGivesTheNextOneSomethingToCompareWith() {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent().deletingLastPathComponent()) }
        #expect(StartupMemory.note(agents("a"), seen: false, now: start, file: file).isEmpty)
        #expect(StartupMemory.note(agents("a", "b"), now: start.addingTimeInterval(7 * 86_400), file: file) == ["launchAgent:b"])
    }

    @Test func somethingThatWentAwayAndCameBackIsNewAgain() {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent().deletingLastPathComponent()) }
        _ = StartupMemory.note(agents("a", "b"), now: start, file: file)
        _ = StartupMemory.note(agents("a"), now: start.addingTimeInterval(86_400), file: file)
        #expect(StartupMemory.note(agents("a", "b"), now: start.addingTimeInterval(3 * 86_400), file: file) == ["launchAgent:b"])
    }

    @Test func whatCouldNotBeReadIsNotForgotten() {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent().deletingLastPathComponent()) }
        _ = StartupMemory.note(agents("a", "b"), now: start, file: file)
        // The folder could not be read this time, so nothing of that kind was seen.
        _ = StartupMemory.note([], unread: [.launchAgent], now: start.addingTimeInterval(86_400), file: file)
        #expect(StartupMemory.note(agents("a", "b"), now: start.addingTimeInterval(3 * 86_400), file: file).isEmpty)
    }

    @Test func aKindThatIsReadForTheFirstTimeIsNotNews() {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent().deletingLastPathComponent()) }
        // Without the helper, login items cannot be read.
        _ = StartupMemory.note(agents("a"), unread: [.loginItem], now: start, file: file)
        let login = (id: StartupItem.makeID(.loginItem, "eu.exelban.Stats"), kind: StartupKind.loginItem)
        let later = start.addingTimeInterval(3 * 86_400)
        // The helper is installed: every login item appears at once.
        #expect(StartupMemory.note(agents("a") + [login], now: later, file: file).isEmpty)
        // From now on a login item that appears is new.
        let another = (id: StartupItem.makeID(.loginItem, "com.openai.chat"), kind: StartupKind.loginItem)
        #expect(StartupMemory.note(agents("a") + [login, another], now: later.addingTimeInterval(86_400), file: file)
            == ["loginItem:com.openai.chat"])
    }

    @Test func aDamagedFileCountsAsAFirstScan() throws {
        let file = file()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent().deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: file)
        #expect(StartupMemory.note(agents("a"), now: start, file: file).isEmpty)
        #expect(StartupMemory.load(file) != nil)
    }
}
