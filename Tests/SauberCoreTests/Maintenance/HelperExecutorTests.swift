import Foundation
import Security
import Synchronization
import Testing
@testable import SauberCore

@Suite struct HelperExecutorTests {
    private func executor(_ fx: MaintenanceFixture, users: Set<UInt32> = [501], free: Int64 = 1_000, purgeable: Int64 = 5_000) -> HelperExecutor {
        HelperExecutor(
            root: fx.root, userExists: { users.contains($0) }, isAdministrator: { $0 == 501 },
            volumeSpace: { (free, purgeable) }, daemonOwner: getuid())
    }

    // MARK: - Who may ask

    @Test func aStandardUserGetsNothingDone() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try launchd(fx, loaded: true)
        try fx.tool("/usr/bin/tmutil")
        try fx.file("/Library/Caches/com.vendor.app/blob.bin")
        let run = executor(fx, users: [501, 502])
        for task: HelperTask in [
            .setSystemDaemon(label: vendor, enabled: false), .thinLocalSnapshots, .cleanSystemJunk,
            .removeSystemLeftover(path: "/Library/Caches/com.vendor.app"),
        ] {
            let reply = run.answer(.task(task), callerUID: 502, version: "1.4.2")
            #expect(reply == HelperReply(ok: false, output: "Refused: only an administrator of this Mac can use the helper tool"))
        }
        #expect(fx.calls("launchctl").isEmpty)
        #expect(fx.calls("tmutil").isEmpty)
        #expect(fx.exists("/Library/Caches/com.vendor.app/blob.bin"))
        // The app may still ask which version the helper is.
        #expect(run.answer(.version, callerUID: 502, version: "1.4.2").ok)
    }

    // MARK: - Snapshots

    @Test func listingKeepsOnlyTimeMachinesSnapshots() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.tool("/usr/bin/tmutil", body: """
            echo "Snapshots for volume group containing disk /:"
            echo "com.apple.os.update-3311148EA40C4423005E638F6FA39A5D1993D9249F"
            echo "com.apple.TimeMachine.2026-12-25-061502.local"
            echo "com.apple.os.update-MSUPrepareUpdate"
            echo "com.apple.TimeMachine.2026-12-25-071448.local"
            """)
        let reply = executor(fx).execute(.listLocalSnapshots, callerUID: 501)
        #expect(reply.ok)
        #expect(reply.output == "com.apple.TimeMachine.2026-12-25-061502.local\ncom.apple.TimeMachine.2026-12-25-071448.local")
        #expect(reply.bytes == 5_000)
        #expect(fx.calls("tmutil") == ["listlocalsnapshots /"])

        let snapshots = LocalSnapshots(reply: reply)
        #expect(snapshots.count == 2)
        #expect(snapshots.bytes == 5_000)
        #expect(snapshots.isEstimate)
    }

    @Test func noSnapshotsHoldNothing() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.tool("/usr/bin/tmutil", body: """
            echo "Snapshots for volume group containing disk /:"
            echo "com.apple.os.update-MSUPrepareUpdate"
            """)
        let reply = executor(fx).execute(.listLocalSnapshots, callerUID: 501)
        #expect(reply.ok)
        #expect(reply.output.isEmpty)
        #expect(reply.bytes == 0)
        #expect(LocalSnapshots(reply: reply).count == 0)
    }

    @Test func thinningReportsTheSpaceThatCameBack() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let marker = fx.url("/thinned").path
        try fx.tool("/usr/bin/tmutil", body: "touch '\(marker)'\necho 'Thinned local snapshots:'\necho '2026-12-25-061502'")
        let executor = HelperExecutor(
            root: fx.root, isAdministrator: { $0 == 501 },
            volumeSpace: { FileManager.default.fileExists(atPath: marker) ? (9_000, 0) : (1_000, 0) })
        let reply = executor.execute(.thinLocalSnapshots, callerUID: 501)
        #expect(reply.ok)
        #expect(reply.bytes == 8_000)
        #expect(reply.output.contains("Thinned local snapshots"))
        #expect(fx.calls("tmutil") == ["thinlocalsnapshots / 999999999999999 4"])
    }

    @Test func aFailedThinningReturnsNothing() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.tool("/usr/bin/tmutil", body: "echo 'tmutil: not permitted' >&2", status: 1)
        let reply = executor(fx).execute(.thinLocalSnapshots, callerUID: 501)
        #expect(!reply.ok)
        #expect(reply.bytes == 0)
        #expect(reply.output == "tmutil: not permitted")
    }

    // MARK: - The other tools

    @Test func eachTaskRunsItsFixedCommand() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        for tool in ["/usr/bin/dscacheutil", "/usr/bin/killall", "/usr/bin/mdutil", "/usr/sbin/diskutil", "/usr/bin/sfltool"] {
            try fx.tool(tool, body: "echo done")
        }
        let run = executor(fx)

        #expect(run.execute(.flushDNSCache, callerUID: 501) == HelperReply(ok: true))
        #expect(fx.calls("dscacheutil") == ["-flushcache"])
        #expect(fx.calls("killall") == ["-HUP mDNSResponder"])

        #expect(run.execute(.reindexSpotlight, callerUID: 501) == HelperReply(ok: true, output: "done"))
        #expect(fx.calls("mdutil") == ["-E /"])

        #expect(run.execute(.verifyStartupDisk, callerUID: 501).ok)
        #expect(run.execute(.resetHomePermissions(uid: 501), callerUID: 501).ok)
        #expect(fx.calls("diskutil") == ["verifyVolume /", "resetUserPermissions / 501"])

        #expect(run.execute(.dumpBackgroundItems, callerUID: 501).ok)
        #expect(fx.calls("sfltool") == ["dumpbtm"])
    }

    @Test func theRecordOfBackgroundItemsIsPassedOnUnchanged() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.tool("/usr/bin/sfltool", body: "printf '\\n Records for UID 501\\n\\n  #1:\\n\\n'\necho 'a warning' >&2")
        let reply = executor(fx).execute(.dumpBackgroundItems, callerUID: 501)
        #expect(reply == HelperReply(ok: true, output: "\n Records for UID 501\n\n  #1:\n\n"))

        try fx.tool("/usr/bin/sfltool", body: "echo 'half'\necho 'not permitted' >&2", status: 1)
        #expect(executor(fx).execute(.dumpBackgroundItems, callerUID: 501) == HelperReply(ok: false, output: "half\nnot permitted"))
    }

    // MARK: - Launch daemons

    /// The daemons that came with the stand-in macOS.
    private func systemDaemons(_ fx: MaintenanceFixture) throws {
        let file = try fx.folder("/System/Library/LaunchDaemons").appendingPathComponent("ssh.plist")
        try PropertyListSerialization.data(fromPropertyList: ["Label": "com.openssh.sshd"], format: .xml, options: 0).write(to: file)
    }

    /// A stand-in launchd that knows one job: "/loaded" exists while it is loaded.
    /// `stuck` keeps `bootout` and `bootstrap` from working.
    private func launchd(_ fx: MaintenanceFixture, loaded: Bool, stuck: Bool = false) throws {
        let marker = fx.url("/loaded")
        try systemDaemons(fx)
        if loaded { try fx.file("/loaded", bytes: 1) }
        let change = stuck ? "echo 'Operation not permitted' >&2; exit 1" : ""
        try fx.tool("/bin/launchctl", body: """
            case "$1" in
              print) [ -e '\(marker.path)' ] || exit 113 ;;
              bootout) \(stuck ? change : "rm -f '\(marker.path)'") ;;
              bootstrap) \(stuck ? change : "touch '\(marker.path)'") ;;
            esac
            """)
    }

    @discardableResult
    private func daemonFile(_ fx: MaintenanceFixture, _ name: String, label: String, mode: Int = 0o644) throws -> URL {
        let folder = try fx.folder("/Library/LaunchDaemons")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        let file = folder.appendingPathComponent(name)
        try PropertyListSerialization.data(fromPropertyList: ["Label": label], format: .xml, options: 0).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
        return file
    }

    private let vendor = "com.vendor.daemon"
    private var target: String { "system/" + vendor }

    @Test func turningADaemonOffAlsoStopsIt() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try launchd(fx, loaded: true)
        #expect(executor(fx).execute(.setSystemDaemon(label: vendor, enabled: false), callerUID: 501) == HelperReply(ok: true))
        #expect(fx.calls("launchctl") == ["disable \(target)", "print \(target)", "bootout \(target)"])
        #expect(!fx.exists("/loaded"))
    }

    @Test func aDaemonThatIsNotRunningIsOnlyTurnedOff() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try launchd(fx, loaded: false)
        #expect(executor(fx).execute(.setSystemDaemon(label: vendor, enabled: false), callerUID: 501) == HelperReply(ok: true))
        #expect(fx.calls("launchctl") == ["disable \(target)", "print \(target)"])
    }

    @Test func turningADaemonOnAlsoStartsItFromItsOwnFile() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try launchd(fx, loaded: false)
        // The file is found by the label inside it, not by its name.
        try daemonFile(fx, "\(vendor).plist", label: "com.other.daemon")
        let file = try daemonFile(fx, "vendor-helper.plist", label: vendor)
        #expect(executor(fx).execute(.setSystemDaemon(label: vendor, enabled: true), callerUID: 501) == HelperReply(ok: true))
        #expect(fx.calls("launchctl") == ["enable \(target)", "print \(target)", "bootstrap system \(file.path)"])
        #expect(fx.exists("/loaded"))
    }

    @Test func aDaemonFileThatOthersCanChangeIsNotStarted() throws {
        let label = vendor
        let setUps: [(String, (MaintenanceFixture) throws -> Void)] = [
            ("no file", { _ in }),
            ("a file others can write", { try daemonFile($0, "a.plist", label: label, mode: 0o666) }),
            ("a file its group can write", { try daemonFile($0, "a.plist", label: label, mode: 0o664) }),
            ("a folder others can write", {
                try daemonFile($0, "a.plist", label: label)
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o777], ofItemAtPath: $0.url("/Library/LaunchDaemons").path)
            }),
            ("a link", {
                let real = try daemonFile($0, "a.txt", label: label)
                try FileManager.default.createSymbolicLink(
                    at: real.deletingLastPathComponent().appendingPathComponent("a.plist"), withDestinationURL: real)
            }),
            ("not a property list", { try $0.file("/Library/LaunchDaemons/a.plist") }),
        ]
        for (what, setUp) in setUps {
            let fx = try MaintenanceFixture()
            defer { fx.cleanUp() }
            try launchd(fx, loaded: false)
            try setUp(fx)
            let reply = executor(fx).execute(.setSystemDaemon(label: vendor, enabled: true), callerUID: 501)
            #expect(reply.ok)
            #expect(reply.output == "\(vendor) is on and starts when the Mac restarts", "\(what)")
            #expect(!fx.calls("launchctl").contains { $0.hasPrefix("bootstrap") }, "\(what)")
        }
    }

    @Test func aFileOfAnotherOwnerIsNotStarted() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try launchd(fx, loaded: false)
        try daemonFile(fx, "a.plist", label: vendor)
        // As the helper is set up for real: only root's files count.
        let reply = HelperExecutor(root: fx.root, isAdministrator: { $0 == 501 }).execute(.setSystemDaemon(label: vendor, enabled: true), callerUID: 501)
        #expect(reply.ok)
        #expect(!fx.calls("launchctl").contains { $0.hasPrefix("bootstrap") })
    }

    @Test func aDaemonThatWillNotStopIsOffAndTheReplySaysWhen() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try launchd(fx, loaded: true, stuck: true)
        let reply = executor(fx).execute(.setSystemDaemon(label: vendor, enabled: false), callerUID: 501)
        #expect(reply.ok)
        #expect(reply.output == "\(vendor) is off and stops when the Mac restarts: Operation not permitted")
    }

    @Test func aSettingThatLaunchdRefusesIsAFailure() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try systemDaemons(fx)
        try fx.tool("/bin/launchctl", body: "echo 'no' >&2", status: 1)
        #expect(executor(fx).execute(.setSystemDaemon(label: vendor, enabled: false), callerUID: 501)
            == HelperReply(ok: false, output: "no"))
        #expect(fx.calls("launchctl") == ["disable \(target)"])
    }

    @Test func aFlushThatHalfWorksIsAFailureThatSaysWhich() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.tool("/usr/bin/dscacheutil")
        try fx.tool("/usr/bin/killall", body: "echo 'Operation not permitted' >&2", status: 1)
        let reply = executor(fx).execute(.flushDNSCache, callerUID: 501)
        #expect(!reply.ok)
        #expect(reply.output == "killall -HUP mDNSResponder: Operation not permitted")
    }

    @Test func aMissingToolIsAFailure() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let reply = executor(fx).execute(.reindexSpotlight, callerUID: 501)
        #expect(!reply.ok)
        #expect(!reply.output.isEmpty)
    }

    // MARK: - Refusals: nothing is run

    @Test func refusedArgumentsNeverReachATool() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try systemDaemons(fx)
        try fx.tool("/bin/launchctl")
        try fx.tool("/usr/sbin/diskutil")
        let run = executor(fx, users: [501, 502])

        let refused: [HelperTask] = [
            .setSystemDaemon(label: "com.apple.mDNSResponder", enabled: false),
            .setSystemDaemon(label: "com.openssh.sshd", enabled: true),
            .setSystemDaemon(label: AppInfo.helperLabel, enabled: false),
            .setSystemDaemon(label: "com.vendor.daemon; rm -rf /", enabled: false),
            .setSystemDaemon(label: "", enabled: true),
            .resetHomePermissions(uid: 0),
            .resetHomePermissions(uid: 502),
            .resetHomePermissions(uid: 9_999),
            .removeSystemLeftover(path: "/etc/hosts"),
            .removeSystemLeftover(path: "/Library/Caches/../../etc/com.vendor.app"),
            .removeSystemLeftover(path: "/Library/Caches/com.apple.thing"),
        ]
        for task in refused {
            let reply = run.execute(task, callerUID: 501)
            #expect(!reply.ok, "\(task) should be refused")
            #expect(reply.output.hasPrefix("Refused: "), "\(task): \(reply.output)")
            #expect(reply.bytes == 0)
        }
        #expect(fx.calls("launchctl").isEmpty)
        #expect(fx.calls("diskutil").isEmpty)
    }

    // MARK: - Leftovers

    @Test func aLeftoverIsRemovedWithEverythingInItAndNothingBeyond() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Library/Application Support/com.vendor.app/data/big.bin", bytes: 50_000)
        try fx.file("/Library/Application Support/com.vendor.other/keep.bin")
        try fx.file("/Users/tester/Documents/thesis.txt")
        try fx.link("/Library/Application Support/com.vendor.app/data/link", to: "/Users/tester/Documents")

        let reply = executor(fx).execute(.removeSystemLeftover(path: "/Library/Application Support/com.vendor.app"), callerUID: 501)
        #expect(reply.ok)
        #expect(reply.bytes >= 50_000)
        #expect(!fx.exists("/Library/Application Support/com.vendor.app"))
        #expect(fx.exists("/Library/Application Support/com.vendor.other/keep.bin"))
        #expect(fx.exists("/Users/tester/Documents/thesis.txt"))
    }

    @Test func aLeftoverThatIsALinkIsRefusedAndStays() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Users/tester/Documents/thesis.txt")
        try fx.link("/Library/Caches/com.vendor.app", to: "/Users/tester/Documents")
        let reply = executor(fx).execute(.removeSystemLeftover(path: "/Library/Caches/com.vendor.app"), callerUID: 501)
        #expect(!reply.ok)
        #expect(reply.output.hasPrefix("Refused: "))
        #expect(fx.exists("/Library/Caches/com.vendor.app"))
        #expect(fx.exists("/Users/tester/Documents/thesis.txt"))
    }

    // MARK: - System junk

    @Test func systemJunkIsMeasuredThenCleared() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Library/Caches/com.vendor.app/blob.bin", bytes: 30_000)
        try fx.file("/Library/Logs/old.log", bytes: 10_000, daysOld: 20)
        try fx.file("/Library/Logs/new.log")
        let run = executor(fx)

        let measured = run.execute(.measureSystemJunk, callerUID: 501)
        #expect(measured.ok)
        #expect(measured.bytes >= 40_000)
        #expect(measured.output.split(separator: "\n").map { $0.split(separator: "\t").last.map(String.init) } == [
            "/Library/Caches/com.vendor.app", "/Library/Logs",
        ])
        #expect(fx.exists("/Library/Caches/com.vendor.app/blob.bin"))

        let cleaned = run.execute(.cleanSystemJunk, callerUID: 501)
        #expect(cleaned.ok)
        #expect(cleaned.bytes == measured.bytes)
        // The cache folder is emptied and stays.
        #expect(!fx.exists("/Library/Caches/com.vendor.app/blob.bin"))
        #expect(fx.exists("/Library/Caches/com.vendor.app"))
        #expect(!fx.exists("/Library/Logs/old.log"))
        #expect(fx.exists("/Library/Logs/new.log"))
    }

    @Test func aCacheThatCannotBeClearedIsNamedAndTheRestStillCounts() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Library/Caches/com.vendor.app/blob.bin", bytes: 30_000)
        let locked = try fx.folder("/Library/Caches/com.vendor.locked")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        let reply = executor(fx).execute(.cleanSystemJunk, callerUID: 501)
        #expect(reply.ok)
        #expect(reply.bytes >= 30_000)
        #expect(reply.output.hasSuffix("Left in place:\n/Library/Caches/com.vendor.locked could not be opened"))

        // Nothing went and something was in the way: that is a failure.
        #expect(!executor(fx).execute(.cleanSystemJunk, callerUID: 501).ok)
    }

    // MARK: - Requests

    @Test func theVersionQuestionIsAnsweredWithoutRunningAnything() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let reply = executor(fx).answer(.version, callerUID: nil, version: "1.4.2")
        #expect(reply == HelperReply(ok: true, output: "1.4.2"))
    }
}

@Suite struct HelperWireTests {
    @Test func everyRequestSurvivesTheTrip() throws {
        let requests: [HelperRequest] = [
            .version, .task(.thinLocalSnapshots), .task(.listLocalSnapshots), .task(.flushDNSCache),
            .task(.reindexSpotlight), .task(.verifyStartupDisk), .task(.resetHomePermissions(uid: 501)),
            .task(.dumpBackgroundItems), .task(.setSystemDaemon(label: "com.vendor.daemon", enabled: true)),
            .task(.measureSystemJunk), .task(.cleanSystemJunk),
            .task(.removeSystemLeftover(path: "/Library/Caches/com.vendor.app")),
        ]
        for request in requests {
            #expect(try HelperWire.decodeRequest(HelperWire.encode(request)) == request)
        }
    }

    @Test func repliesSurviveTheTrip() throws {
        let reply = HelperReply(ok: true, output: "line one\nline two", bytes: 21_500_000_000)
        #expect(try HelperWire.decodeReply(HelperWire.encode(reply)) == reply)
    }

    @Test func somethingElseIsNotARequest() {
        #expect(throws: HelperWire.WireError.unreadable) { try HelperWire.decodeRequest(Data("rm -rf /".utf8)) }
        #expect(throws: HelperWire.WireError.unreadable) { try HelperWire.decodeRequest(Data(#"{"run":{"command":"id"}}"#.utf8)) }
        #expect(throws: HelperWire.WireError.unreadable) { try HelperWire.decodeRequest(Data()) }
        #expect(throws: HelperWire.WireError.unreadable) { try HelperWire.decodeReply(Data("no".utf8)) }
    }

    @Test func anOversizedRequestIsRefusedUnread() {
        let huge = Data(repeating: 0x20, count: HelperWire.maximumRequestBytes + 1)
        #expect(throws: HelperWire.WireError.tooLarge) { try HelperWire.decodeRequest(huge) }
    }

    @Test func aVeryLongOutputIsCut() throws {
        let reply = HelperReply(ok: true, output: String(repeating: "x", count: HelperWire.maximumOutputBytes + 100))
        let decoded = try HelperWire.decodeReply(HelperWire.encode(reply))
        #expect(decoded.ok)
        #expect(decoded.output.utf8.count < HelperWire.maximumOutputBytes + 10)
        #expect(decoded.output.hasSuffix("…"))
    }

    @Test func everyTaskHasATimeLimitAndTheToolTasksTheirCommands() {
        #expect(HelperTask.flushDNSCache.commandLines == ["dscacheutil -flushcache", "killall -HUP mDNSResponder"])
        #expect(HelperTask.resetHomePermissions(uid: 501).commandLines == ["diskutil resetUserPermissions / 501"])
        #expect(HelperTask.setSystemDaemon(label: "a.b.c", enabled: false).commandLines
            == ["launchctl disable system/a.b.c", "launchctl bootout system/a.b.c"])
        #expect(HelperTask.setSystemDaemon(label: "a.b.c", enabled: true).commandLines
            == ["launchctl enable system/a.b.c", "launchctl bootstrap system /Library/LaunchDaemons/a.b.c.plist"])
        #expect(HelperTask.cleanSystemJunk.commandLines.isEmpty)
        #expect(HelperTask.verifyStartupDisk.timeout > HelperTask.flushDNSCache.timeout)
    }
}

@Suite struct HelperSigningTests {
    @Test func aTeamIsTenCapitalsAndDigits() {
        #expect(HelperSigning.isTeamIdentifier("AB12CD34EF"))
        for text in ["", "ab12cd34ef", "AB12CD34E", "AB12CD34EFG", "AB12CD34E\"", "AB12 CD34E", "ÄB12CD34EF"] {
            #expect(!HelperSigning.isTeamIdentifier(text), "\(text) is not a team")
        }
    }

    @Test func theRequirementNamesTheTeamAndNothingElse() {
        #expect(HelperSigning.requirement(team: "AB12CD34EF") == "anchor apple generic and certificate leaf[subject.OU] = \"AB12CD34EF\"")
        #expect(HelperSigning.requirement(team: "\" or anchor") == nil)
        #expect(SauberHelperClient(team: "not a team") == nil)
        #expect(SauberHelperClient(team: "AB12CD34EF") != nil)
    }

    @Test func theHelperAnswersOnlySaubersAppAndCommand() {
        #expect(HelperSigning.appIdentifiers == ["io.github.roeehrl.sauber", "io.github.roeehrl.sauber.cli"])
        #expect(HelperSigning.requirement(team: "AB12CD34EF", identifiers: HelperSigning.appIdentifiers)
            == "(identifier \"io.github.roeehrl.sauber\" or identifier \"io.github.roeehrl.sauber.cli\") and anchor apple generic and certificate leaf[subject.OU] = \"AB12CD34EF\"")
    }

    @Test func theAppTalksOnlyToSaubersHelper() {
        #expect(HelperSigning.helperIdentifiers == [AppInfo.helperLabel])
        #expect(HelperSigning.requirement(team: "AB12CD34EF", identifiers: HelperSigning.helperIdentifiers)
            == "(identifier \"io.github.roeehrl.sauber.helper\") and anchor apple generic and certificate leaf[subject.OU] = \"AB12CD34EF\"")
    }

    @Test func aRequirementIsNeverBuiltFromAnythingElse() {
        #expect(HelperSigning.requirement(team: "AB12CD34EF", identifiers: []) == nil)
        #expect(HelperSigning.requirement(team: "not a team", identifiers: HelperSigning.appIdentifiers) == nil)
        for identifier in ["", "a b", "a\" or anchor apple", "a/b", "sauber*", "naïve.app"] {
            #expect(HelperSigning.requirement(team: "AB12CD34EF", identifiers: ["io.github.roeehrl.sauber", identifier]) == nil)
            #expect(!HelperSigning.isSigningIdentifier(identifier))
        }
        #expect(HelperSigning.isSigningIdentifier("io.github.roeehrl.sauber-2.cli"))
    }

    @Test func theRequirementsAreOnesMacOSUnderstands() throws {
        for identifiers in [HelperSigning.appIdentifiers, HelperSigning.helperIdentifiers] {
            let text = try #require(HelperSigning.requirement(team: "AB12CD34EF", identifiers: identifiers))
            var requirement: SecRequirement?
            #expect(SecRequirementCreateWithString(text as CFString, SecCSFlags(), &requirement) == errSecSuccess)
            #expect(requirement != nil)
        }
    }

    @Test func onlySauberCountsAsTheApp() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        func app(_ name: String, identifier: String?) throws -> URL {
            let app = try fx.folder("/Applications/\(name).app")
            let contents = try fx.folder("/Applications/\(name).app/Contents")
            if let identifier {
                let info: [String: Any] = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": "1.0"]
                try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                    .write(to: contents.appendingPathComponent("Info.plist"))
            }
            return app
        }
        #expect(SauberBundle.isSauber(try app("Sauber", identifier: AppInfo.bundleID)))
        #expect(!SauberBundle.isSauber(try app("Xcode", identifier: "com.apple.dt.Xcode")))
        #expect(!SauberBundle.isSauber(try app("Other", identifier: AppInfo.bundleID + ".other")))
        #expect(!SauberBundle.isSauber(try app("Bare", identifier: nil)))
        #expect(!SauberBundle.isSauber(fx.url("/Applications/Missing.app")))
        // The test runner is not inside Sauber.app, whatever app it is inside.
        #expect(SauberBundle.url == nil)
        #expect(!SauberBundle.showsSampleData)
        #expect(await HelperFactory.make().status() == .unavailable)
    }
}

@Suite struct HelperClientTests {
    @Test func anAppThatWasReplacedWhileOpenSaysSo() async throws {
        let onDisk = Mutex("1.4.2")
        let made = SauberHelperClient(team: "AB12CD34EF", versionOnDisk: { onDisk.withLock { $0 } })
        let client = try #require(made)
        // A test is not inside Sauber.app, so a task goes nowhere, for another reason.
        await #expect { try await client.run(.flushDNSCache) } throws: { !"\($0)".contains("reopen") }

        onDisk.withLock { $0 = "1.5.0" }
        await #expect { try await client.run(.flushDNSCache) } throws: {
            "\($0)" == "Sauber was updated while it was open. Quit and reopen it to use the helper tool"
        }
    }
}

@Suite struct HelperRefreshTests {
    @Test func anOlderHelperIsRegisteredAgain() async {
        let helper = MaintenanceFakeHelper(status: .installed, version: "1.4.2")
        let outcome = await HelperRefresh.refreshIfOutdated(helper, appVersion: "1.5.0")
        #expect(outcome == .refreshed(from: "1.4.2"))
        #expect(await helper.uninstalls == 1)
        #expect(await helper.installs == 1)
        #expect(await helper.status() == .installed)
    }

    @Test func aHelperOfTheSameVersionIsLeftAlone() async {
        let helper = MaintenanceFakeHelper(status: .installed, version: "1.5.0")
        #expect(await HelperRefresh.refreshIfOutdated(helper, appVersion: "1.5.0") == .current)
        #expect(await helper.uninstalls == 0)
        #expect(await helper.installs == 0)
    }

    @Test func aHelperThatIsNotInstalledIsLeftAlone() async {
        for status in [HelperStatus.notInstalled, .needsApproval, .unavailable] {
            let helper = MaintenanceFakeHelper(status: status, version: "1.0.0")
            #expect(await HelperRefresh.refreshIfOutdated(helper, appVersion: "1.5.0") == .current)
            #expect(await helper.installs == 0)
        }
    }

    @Test func aHelperThatDoesNotAnswerIsLeftAlone() async {
        let helper = MaintenanceFakeHelper(status: .installed, version: nil)
        #expect(await HelperRefresh.refreshIfOutdated(helper, appVersion: "1.5.0") == .current)
        #expect(await helper.uninstalls == 0)
    }

    @Test func theStandInHelperSaysSo() async {
        let helper = UnavailableHelper()
        #expect(await helper.status() == .unavailable)
        #expect(await HelperRefresh.refreshIfOutdated(helper) == .current)
    }
}
