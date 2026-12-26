import Foundation
import Testing
@testable import SauberCore

@Suite struct LaunchdJobTests {
    private func job(_ keys: [String: Any], label: String = "com.example.job") throws -> LaunchdJob {
        var dict = keys
        dict["Label"] = label
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        guard case .job(let job) = LaunchdJob.parse(data, fallbackLabel: "fallback") else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        return job
    }

    @Test func readsProgramAndArguments() throws {
        let j = try job(["ProgramArguments": ["/bin/zsh", "/Users/you/bin/backup-sync.sh"], "StartInterval": 1800])
        #expect(j.label == "com.example.job")
        #expect(j.program == "/bin/zsh")
        #expect(j.arguments == ["/Users/you/bin/backup-sync.sh"])
        #expect(j.startInterval == 1800)
        #expect(j.hasTimer)
        #expect(!j.disabled)
    }

    @Test func programKeyWinsOverTheFirstArgument() throws {
        let j = try job(["Program": "/usr/local/bin/real", "ProgramArguments": ["shown-name", "--flag"]])
        #expect(j.program == "/usr/local/bin/real")
        #expect(j.arguments == ["--flag"])
    }

    @Test func aFileWithoutAProgramIsNotAJob() throws {
        // Google's updater leaves empty property lists behind to block its old agent.
        let empty = try PropertyListSerialization.data(fromPropertyList: [String: Any](), format: .xml, options: 0)
        #expect(LaunchdJob.parse(empty, fallbackLabel: "x") == .notAJob)
        #expect(LaunchdJob.parse(Data("not a plist".utf8), fallbackLabel: "x") == .notAJob)
        let onlyLabel = try PropertyListSerialization.data(fromPropertyList: ["Label": "x"], format: .xml, options: 0)
        #expect(LaunchdJob.parse(onlyLabel, fallbackLabel: "x") == .notAJob)
    }

    @Test func aMissingLabelFallsBackToTheFileName() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["ProgramArguments": ["/bin/true"]], format: .xml, options: 0)
        guard case .job(let j) = LaunchdJob.parse(data, fallbackLabel: "from.file.name") else {
            Issue.record("not read as a job")
            return
        }
        #expect(j.label == "from.file.name")
    }

    @Test func saysWhenInPlainWords() throws {
        #expect(try job(["Program": "/x", "StartInterval": 1800]).when(kind: .launchAgent) == "Every 30 minutes")
        #expect(try job(["Program": "/x", "StartInterval": 3600]).when(kind: .launchAgent) == "Every hour")
        #expect(try job(["Program": "/x", "StartInterval": 45]).when(kind: .launchAgent) == "Every 45 seconds")
        #expect(try job(["Program": "/x", "StartInterval": 172_800]).when(kind: .launchAgent) == "Every 2 days")
        #expect(try job(["Program": "/x", "RunAtLoad": true]).when(kind: .launchAgent) == "At login")
        #expect(try job(["Program": "/x", "RunAtLoad": true]).when(kind: .launchDaemon) == "At startup")
        #expect(try job(["Program": "/x", "RunAtLoad": true, "StartInterval": 120]).when(kind: .launchDaemon)
            == "At startup, then every 2 minutes")
        #expect(try job(["Program": "/x", "RunAtLoad": true, "KeepAlive": true]).when(kind: .launchAgent)
            == "At login, and kept running")
        #expect(try job(["Program": "/x", "KeepAlive": ["SuccessfulExit": false]]).when(kind: .launchAgent)
            == "At login, and restarted if it fails")
        #expect(try job(["Program": "/x", "StartCalendarInterval": ["Hour": 9, "Minute": 0]]).when(kind: .launchAgent)
            == "Daily at 09:00")
        #expect(try job(["Program": "/x", "StartCalendarInterval": ["Weekday": 0, "Hour": 10]]).when(kind: .launchAgent)
            == "Sundays at 10:00")
        #expect(try job(["Program": "/x", "StartCalendarInterval": [["Hour": 9], ["Hour": 17], ["Hour": 23]]])
            .when(kind: .launchAgent) == "Daily at 09:00 and 2 more times")
        #expect(try job(["Program": "/x", "StartCalendarInterval": ["Day": 1, "Hour": 3, "Minute": 30]]).when(kind: .launchAgent)
            == "Monthly on day 1 at 03:30")
        #expect(try job(["Program": "/x", "MachServices": ["com.example.service": true]]).when(kind: .launchDaemon)
            == "When another program asks for it")
        #expect(try job(["Program": "/x", "RunAtLoad": true, "WatchPaths": ["/tmp/x"]]).when(kind: .launchDaemon)
            == "At startup, then when a watched file changes")
        #expect(try job(["Program": "/x"]).when(kind: .launchAgent) == "Only when it is started by hand")
    }

    @Test func readsTheDisabledKeyAndBundlePrograms() throws {
        #expect(try job(["Program": "/x", "Disabled": true]).disabled)
        let bundled = try job(["BundleProgram": "Contents/MacOS/Host", "ProgramArguments": ["Host", "--service"]])
        #expect(bundled.bundleProgram == "Contents/MacOS/Host")
        #expect(bundled.arguments == ["--service"])
    }
}

@Suite struct LaunchctlOutputTests {
    @Test func readsWhatIsTurnedOff() {
        let text = """

        \tdisabled services = {
        \t\t"actions.runner.example.mac-3" => enabled
        \t\t"com.apple.Siri.agent" => disabled
        \t\t"homebrew.mxcl.postgresql@17" => disabled
        \t}

        """
        let table = LaunchctlOutput.disabled(text)
        #expect(table == [
            "actions.runner.example.mac-3": false, "com.apple.Siri.agent": true, "homebrew.mxcl.postgresql@17": true,
        ])
    }

    @Test func readsTheOlderTrueFalseForm() {
        let table = LaunchctlOutput.disabled("\tdisabled services = {\n\t\t\"a.b\" => true\n\t\t\"c.d\" => false\n\t}\n")
        #expect(table == ["a.b": true, "c.d": false])
    }

    @Test func readsTheJobsOfADomain() {
        let text = """
        gui/501 = {
        \ttype = gui
        \tservices = {
        \t\t   79372      - \tactions.runner.example.mac-4
        \t\t       0      0 \tcom.google.GoogleUpdater.wake
        \t\t   40463    -15 \tcom.fieldnotes.app
        \t}

        \tunmanaged processes = {
        \t\t       1      - \tnot.a.service
        \t}

        \tdisabled services = {
        \t\t"com.apple.Siri.agent" => disabled
        \t}
        }
        """
        let jobs = LaunchctlOutput.services(text)
        #expect(jobs.count == 3)
        #expect(jobs["actions.runner.example.mac-4"] == LaunchdJobState(pid: 79372, lastExit: nil))
        #expect(jobs["com.google.GoogleUpdater.wake"] == LaunchdJobState(pid: nil, lastExit: 0))
        #expect(jobs["com.fieldnotes.app"] == LaunchdJobState(pid: 40463, lastExit: -15))
        #expect(jobs["com.fieldnotes.app"]?.isRunning == true)
    }

    @Test func readsTheListCommand() {
        let jobs = LaunchctlOutput.list("PID\tStatus\tLabel\n-\t0\tcom.example.idle\n909\t0\tcom.openssh.ssh-agent\n")
        #expect(jobs["com.example.idle"] == LaunchdJobState(pid: nil, lastExit: 0))
        #expect(jobs["com.openssh.ssh-agent"]?.pid == 909)
    }

    @Test func readsOneJobWhoseFileCannotBeOpened() {
        let text = """
        system/com.example.daemon = {
        \tactive count = 1
        \tpath = /Library/LaunchDaemons/com.example.daemon.plist
        \ttype = LaunchDaemon
        \tstate = running

        \tprogram = /usr/local/bin/exampled
        \targuments = {
        \t\t/usr/local/bin/exampled
        \t\t--serve
        \t\t--port=8080
        \t}

        \tdefault environment = {
        \t\tPATH => /usr/bin:/bin:/usr/sbin:/sbin
        \t}

        \tLWCR = {
        \t\t"reqs" => {
        \t\t\t"team-identifier" => "ABCDE12345"
        \t\t}
        \t\t"vers" => 1
        \t}

        \tdomain = system
        \tpid = 350
        \tlast exit code = 0
        \trun interval = 30 seconds
        \tproperties = keepalive | runatload | inferred program
        }
        """
        let detail = LaunchctlOutput.service(text)
        #expect(detail.startInterval == 30)
        #expect(LaunchctlOutput.service("gui/501/x = {\n\tpath = (submitted by smd.102)\n}").plistPath == nil)
        #expect(detail.program == "/usr/local/bin/exampled")
        #expect(detail.arguments == ["--serve", "--port=8080"])
        #expect(detail.plistPath == "/Library/LaunchDaemons/com.example.daemon.plist")
        #expect(detail.state.pid == 350)
        #expect(detail.state.lastExit == 0)
        #expect(detail.runAtLoad)
        #expect(detail.keepAlive)
    }
}

@Suite struct BackgroundItemsParserTests {
    private let records = BackgroundItemsParser.parse(BackgroundItemsFixture.dump)

    @Test func readsEveryRecordWithItsUser() {
        #expect(records.count == 7)
        #expect(records.filter { $0.uid == -2 }.count == 2)
        #expect(records.filter { $0.uid == 501 }.count == 5)
    }

    @Test func readsTheFieldsOfALegacyDaemon() throws {
        let daemon = try #require(records.first { $0.identifier == "16.com.northfield.starprinter.helper" })
        #expect(daemon.name == "Star Printer Helper")
        #expect(daemon.developerName == "Northfield Software")
        #expect(daemon.type == "legacy daemon")
        #expect(daemon.typeCode == 0x10010)
        #expect(daemon.flags == ["legacy"])
        #expect(daemon.isDaemon && daemon.isLegacy && !daemon.isAgent && !daemon.isLoginItem)
        #expect(daemon.label == "com.northfield.starprinter.helper")
        #expect(daemon.absolutePath == "/Library/LaunchDaemons/com.northfield.starprinter.helper.plist")
        #expect(daemon.executablePath == "/Library/PrivilegedHelperTools/com.northfield.starprinter.helper")
        #expect(daemon.parentIdentifier == "Northfield Software")
        #expect(daemon.isOn)
    }

    @Test func aDeveloperRecordHasNoPlaceAndListsItsItems() throws {
        let developer = try #require(records.first { $0.type == "developer" })
        #expect(developer.url == nil)
        #expect(developer.absolutePath == nil)
        #expect(developer.embeddedIdentifiers == ["16.com.northfield.starprinter.helper"])
        #expect(developer.label == "Northfield Software")
    }

    @Test func aHelperInsideAnAppIsGivenRelativeToIt() throws {
        let helper = try #require(records.first { $0.bundleID == "eu.exelban.Stats.LaunchAtLogin" })
        #expect(helper.isLoginItem)
        #expect(helper.absolutePath == nil)
        #expect(helper.relativePath == "Contents/Library/LoginItems/LaunchAtLogin.app")
        #expect(helper.parentIdentifier == "2.eu.exelban.Stats")
        #expect(helper.teamID == "RP2S87B72W")

        let app = try #require(records.first { $0.identifier == "2.eu.exelban.Stats" })
        #expect(app.type == "app")
        #expect(app.absolutePath == "/Applications/Stats.app")
        #expect(app.embeddedIdentifiers == ["4.eu.exelban.Stats.LaunchAtLogin"])
    }

    @Test func readsWhatIsTurnedOffInSystemSettings() throws {
        let whatsapp = try #require(records.first { $0.label == "net.whatsapp.WhatsApp" })
        #expect(whatsapp.disposition == ["disabled", "allowed", "visible", "not notified"])
        #expect(!whatsapp.isOn)

        let updater = try #require(records.first { $0.label == "com.google.GoogleUpdater.wake" })
        #expect(updater.isAgent && updater.isLegacy)
        #expect(!updater.isOn)
        #expect(updater.associatedBundleIDs == ["com.google.GoogleUpdater"])
    }

    @Test func percentEscapesAndNullsAreUndone() throws {
        let old = try #require(records.first { $0.label == "com.example.oldtool" })
        #expect(old.absolutePath == "/Applications/Old Tool.app")
        #expect(old.developerName == nil)
    }

    @Test func somethingBlockedByTheOwnerIsOff() {
        let text = """
         #1:
                         Name: Blocked
                         Type: agent (0x8)
                  Disposition: [enabled, disallowed, visible, notified] (0x9)
                   Identifier: 8.com.example.blocked
        """
        let parsed = BackgroundItemsParser.parse(text)
        #expect(parsed.count == 1)
        #expect(parsed.first?.uid == nil)
        #expect(parsed.first?.isOn == false)
        #expect(parsed.first?.isLegacy == false)
    }

    @Test func anAppOpensAtLoginOnlyWhenItIsEnabledItself() throws {
        // An app has a record because it carries another item...
        let container = try #require(records.first { $0.identifier == "2.eu.exelban.Stats" })
        #expect(container.isApp && !container.opensAtLogin)
        // ...or because the user set it to open at login.
        let parsed = BackgroundItemsParser.parse("""
         #1:
                          Type: app (0x2)
                   Disposition: [enabled, disallowed, hidden, alerted] (pending authorization) (0x5)
            Identifier: 2.com.example.app
             Assoc. Bundle IDs: [com.example.one, com.example.two ]
        """)
        let app = try #require(parsed.first)
        #expect(app.opensAtLogin && app.isEnabled && !app.isAllowed && !app.isOn)
        #expect(app.dispositionCode == 0x5)
        #expect(app.associatedBundleIDs == ["com.example.one", "com.example.two"])
    }

    @Test func typesAndSwitchesAreAlsoReadFromTheirNumbers() throws {
        let parsed = BackgroundItemsParser.parse("""
         #1:
              Type: curated legacy daemon (0x90010)
              Identifier: 16.a
         #2:
              Type: hintergrundagent (0x10008)
              Disposition: (0x2)
              Identifier: 8.b
        """)
        #expect(parsed.count == 2)
        #expect(parsed[0].isDaemon && parsed[0].isLegacy && parsed[0].isOn && !parsed[0].isApp)
        #expect(parsed[1].isAgent && parsed[1].isLegacy && parsed[1].isUnderstood && !parsed[1].isOn)
    }

    @Test func whatCannotBeUnderstoodIsKeptAndMarked() {
        let parsed = BackgroundItemsParser.parse("""
         #1:
              Shape: something new
         #2:
              Type: login item (0x4)
              Identifier: 4.com.example.good
         #3:
              Type: hologram (0x4000)
              Identifier: 16384.com.example.hologram
         MDM Payload UUIDs:
           1: 5E3B9F60-7C12-4D0E-A9B4-1F2C3D4E5F02
        """)
        #expect(parsed.map(\.isUnderstood) == [false, true, false])
    }

    @Test func textThatIsNotADumpGivesNothing() {
        #expect(!BackgroundItemsParser.looksLikeADump("Error fetching the database dump: denied\n"))
        #expect(BackgroundItemsParser.looksLikeADump(BackgroundItemsFixture.dump))
        #expect(BackgroundItemsParser.parse("").isEmpty)
        #expect(BackgroundItemsParser.parse("sfltool: authorization denied\n").isEmpty)
    }
}
