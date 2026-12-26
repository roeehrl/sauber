import Foundation
@testable import SauberCore

/// A stand-in Mac in a temporary folder: a root with /Library and /Applications, and a home
/// folder below it. Nothing outside the folder is read or changed.
struct StartupFixture {
    let root: URL
    let home: URL
    /// The moment the stand-in system thinks it is.
    let now: Date

    init(now: Date = Date(timeIntervalSince1970: 1_798_278_000)) throws {
        self.now = now
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sauber-startup-\(UUID().uuidString)")
        home = root.appendingPathComponent("Users/tester")
        for folder in ["Library/LaunchAgents", "bin"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for folder in ["Library/LaunchAgents", "Library/LaunchDaemons", "Applications"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    /// A context on the fixtures. `helper` stands in for the root helper; `at` moves the clock.
    func context(helper: (any PrivilegedHelper)? = nil, at date: Date? = nil) -> AppContext {
        guard helper != nil || date != nil else { return AppContext.fixture(home: home, root: root) }
        let env = SystemEnvironment.fixture(home: home, root: root, now: date ?? now)
        return AppContext(
            env: env, paths: AppPaths(support: home.appendingPathComponent("Library/Application Support/Sauber")),
            settings: SettingsStore(file: nil), log: ActivityLog(directory: nil), journal: TrashJournal(file: nil),
            helper: helper ?? UnavailableHelper(), moveToTrash: CleanEngine.fixtureTrash(home: home))
    }

    var userAgents: URL { home.appendingPathComponent("Library/LaunchAgents") }
    var sharedAgents: URL { root.appendingPathComponent("Library/LaunchAgents") }
    var daemons: URL { root.appendingPathComponent("Library/LaunchDaemons") }

    /// Writes a launchd property list and returns where it is.
    @discardableResult
    func plist(in folder: URL, _ label: String, _ keys: [String: Any], created: Date? = nil) throws -> URL {
        var dict = keys
        if dict["Label"] == nil { dict["Label"] = label }
        let url = folder.appendingPathComponent("\(label).plist")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0).write(to: url)
        if let created {
            try FileManager.default.setAttributes([.creationDate: created, .modificationDate: created], ofItemAtPath: url.path)
        }
        return url
    }

    /// Writes a file below the root ("/usr/local/bin/tool") or below home ("~/bin/x.sh").
    @discardableResult
    func file(_ path: String, _ contents: String = "", executable: Bool = true) throws -> URL {
        let url = place(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        if executable {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return url
    }

    /// An app in /Applications with an Info.plist.
    @discardableResult
    func app(_ name: String, bundleID: String, in folder: String = "/Applications") throws -> URL {
        let app = place("\(folder)/\(name).app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleName": name]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    func place(_ path: String) -> URL {
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))) }
        return root.appendingPathComponent(String(path.drop(while: { $0 == "/" })))
    }

    /// The stand-in for launchd and code signatures. Signatures are read for real from the
    /// fixture files unless `signed` names a file (by the end of its path).
    func system(_ launchd: FakeLaunchd? = nil, signed: [String: StartupSigning] = [:]) -> StartupSystem {
        let folders = [userAgents, sharedAgents]
        return StartupSystem(
            uid: FakeLaunchd.uid,
            launchctl: { arguments in
                guard let launchd else { return nil }
                return await launchd.run(arguments, folders: folders)
            },
            signature: { url in
                for (suffix, signing) in signed where url.path.hasSuffix(suffix) { return signing }
                return StartupSignature.read(url)
            },
            settle: .zero)
    }
}

/// launchd, as far as the Startup section talks to it. It answers the read commands in the
/// real tool's format and keeps track of what the change commands did.
actor FakeLaunchd {
    static let uid: UInt32 = 501
    static let gui = "gui/501"

    /// Every command that was run, in order.
    private(set) var calls: [[String]] = []
    /// Labels loaded in the user's domain, with the process (0: not running) and last status.
    var guiJobs: [String: (pid: Int, status: Int?)] = [:]
    var systemJobs: [String: (pid: Int, status: Int?)] = [:]
    /// launchd's own record of what is turned off: label → disabled.
    var guiDisabled: [String: Bool] = [:]
    var systemDisabled: [String: Bool] = [:]
    /// Jobs that keep running whatever `bootout` says.
    var unstoppable: Set<String> = []
    /// The "path" of a loaded job, where it is not the file of that name in the fixture's
    /// LaunchAgents folders.
    var paths: [String: String] = [:]
    /// How often a stopped job is still there when it is looked at.
    var lingering: [String: Int] = [:]
    /// What `launchctl print system/<label>` answers for a job, where a test sets it.
    var serviceDetails: [String: String] = [:]

    init(
        guiJobs: [String: (pid: Int, status: Int?)] = [:], systemJobs: [String: (pid: Int, status: Int?)] = [:],
        guiDisabled: [String: Bool] = [:], systemDisabled: [String: Bool] = [:], unstoppable: Set<String> = [],
        serviceDetails: [String: String] = [:], paths: [String: String] = [:], lingering: [String: Int] = [:]
    ) {
        self.guiJobs = guiJobs
        self.systemJobs = systemJobs
        self.guiDisabled = guiDisabled
        self.systemDisabled = systemDisabled
        self.unstoppable = unstoppable
        self.serviceDetails = serviceDetails
        self.paths = paths
        self.lingering = lingering
    }

    /// The commands that change something.
    var changes: [[String]] {
        calls.filter { ["enable", "disable", "bootout", "bootstrap"].contains($0.first ?? "") }
    }

    func isLoaded(_ label: String) -> Bool { guiJobs[label] != nil }

    /// Sets what `launchctl print system/<label>` answers for one job.
    func describe(_ label: String, _ text: String) {
        serviceDetails[label] = text
    }

    func run(_ arguments: [String], folders: [URL]) -> ProcessOutput {
        calls.append(arguments)
        func out(_ status: Int32, _ text: String = "", _ error: String = "") -> ProcessOutput {
            ProcessOutput(status: status, stdout: Data(text.utf8), stderr: Data(error.utf8))
        }
        guard let command = arguments.first else { return out(64) }
        let target = arguments.dropFirst().first ?? ""
        let label = target.hasPrefix(Self.gui + "/") ? String(target.dropFirst(Self.gui.count + 1)) : nil

        switch command {
        case "print-disabled":
            let table = target == "system" ? systemDisabled : guiDisabled
            let lines = table.sorted { $0.key < $1.key }.map { "\t\t\"\($0.key)\" => \($0.value ? "disabled" : "enabled")" }
            return out(0, "\n\tdisabled services = {\n" + lines.joined(separator: "\n") + "\n\t}\n")
        case "print":
            if let label {
                if guiJobs[label] == nil, let left = lingering[label], left > 0, calls.contains(["bootout", target]) {
                    lingering[label] = left - 1
                } else if guiJobs[label] == nil {
                    return out(113, "", "Bad request.\nCould not find service \"\(label)\" in domain for user gui: 501")
                }
                let file = folders.map { $0.appendingPathComponent("\(label).plist") }.first { FSScan.exists($0) }
                let path = paths[label] ?? file?.path ?? "(submitted by smd.102)"
                return out(0, "\(target) = {\n\tactive count = 1\n\tpath = \(path)\n\ttype = LaunchAgent\n\tstate = running\n}\n")
            }
            if target.hasPrefix("system/") {
                let name = String(target.dropFirst("system/".count))
                if let text = serviceDetails[name] { return out(0, text) }
                return out(113, "", "Could not find service \"\(name)\" in domain for system")
            }
            let jobs = target == "system" ? systemJobs : guiJobs
            let lines = jobs.sorted { $0.key < $1.key }.map { label, state in
                "\t\t\(String(repeating: " ", count: 8))\(state.pid)\t\(state.status.map(String.init) ?? "-") \t\(label)"
            }
            return out(0, "\(target) = {\n\ttype = \(target)\n\tservices = {\n" + lines.joined(separator: "\n")
                + "\n\t}\n\n\tdisabled services = {\n\t}\n}\n")
        case "disable":
            guard let label else { return out(1) }
            guiDisabled[label] = true
            return out(0)
        case "enable":
            guard let label else { return out(1) }
            guiDisabled[label] = false
            return out(0)
        case "bootout":
            guard let label, guiJobs[label] != nil else { return out(3, "", "Boot-out failed: 3: No such process") }
            if unstoppable.contains(label) { return out(5, "", "Boot-out failed: 5: Input/output error") }
            guiJobs[label] = nil
            return out(0)
        case "bootstrap":
            guard target == Self.gui, let path = arguments.last else { return out(1) }
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            guard guiDisabled[name] != true else { return out(5, "", "Bootstrap failed: 5: Input/output error") }
            guiJobs[name] = (0, 0)
            return out(0)
        default:
            return out(64)
        }
    }
}

/// The root helper, as far as the Startup section uses it.
actor FakeHelper: PrivilegedHelper {
    /// What `sfltool dumpbtm` printed. Nil: the helper cannot read the record.
    let dump: String?
    private(set) var tasks: [HelperTask] = []

    init(dump: String? = nil) {
        self.dump = dump
    }

    func status() async -> HelperStatus { .installed }
    func version() async -> String? { "1.0.0" }
    func install() async throws {}
    func uninstall() async throws {}

    func run(_ task: HelperTask) async throws -> HelperReply {
        tasks.append(task)
        switch task {
        case .dumpBackgroundItems:
            guard let dump else { return HelperReply(ok: false, output: "sfltool failed") }
            return HelperReply(ok: true, output: dump)
        case .setSystemDaemon:
            return HelperReply(ok: true)
        default:
            throw HelperError.failed("not part of this test")
        }
    }
}

/// `sfltool dumpbtm` output in the shape macOS 27 prints it (the keys, the types and the bits
/// after them are those of its formatter; the entries are made up), for a Mac with two login items
/// (one an app, one a helper inside an app), a launch agent turned off in System Settings,
/// a daemon, and a record whose file is gone. Paths are those of the fixture.
enum BackgroundItemsFixture {
    static let dump = """
    ========================
     Records for UID -2 : FFFFEEEE-DDDD-CCCC-BBBB-AAAAFFFFFFFE
    ========================

     ServiceManagement migrated: true
     Preflighted: true

     Items:

     #1:
                     UUID: 7B1C4E0A-3F52-4C1B-9E55-0C6A3D1F9A10
                     Name: Northfield Software
           Developer Name: Northfield Software
                     Type: developer (0x20)
                    Flags: [  ] (0)
              Disposition: [enabled, allowed, visible, notified] (0xb)
               Identifier: Northfield Software
                      URL: (null)
               Generation: 0
      Embedded Item Identifiers:
        #1: 16.com.northfield.starprinter.helper

     #2:
                     UUID: 2C9E7D11-88A0-4B6E-8F0D-5A1B7C3E4D22
                     Name: Star Printer Helper
           Developer Name: Northfield Software
                     Type: legacy daemon (0x10010)
                    Flags: [ legacy ] (0x1)
              Disposition: [enabled, allowed, visible, notified] (0xb)
               Identifier: 16.com.northfield.starprinter.helper
                      URL: file:///Library/LaunchDaemons/com.northfield.starprinter.helper.plist
          Executable Path: /Library/PrivilegedHelperTools/com.northfield.starprinter.helper
               Generation: 1
        Parent Identifier: Northfield Software

    ========================
     Records for UID 501 : 3F2504E0-4F89-11D3-9A0C-0305E82C3301
    ========================

     ServiceManagement migrated: true
     Preflighted: true

     Items:

     #1:
                     UUID: 0D6A7C2B-1E44-4A77-B0C1-6E2F8A9D3B01
                     Name: Stats
           Developer Name: Serhiy Mytrovtsiy
          Team Identifier: RP2S87B72W
                     Type: app (0x2)
                    Flags: [  ] (0)
              Disposition: [disabled, allowed, visible, notified] (0xa)
               Identifier: 2.eu.exelban.Stats
                      URL: file:///Applications/Stats.app/
               Generation: 4
        Bundle Identifier: eu.exelban.Stats
      Embedded Item Identifiers:
        #1: 4.eu.exelban.Stats.LaunchAtLogin

     #2:
                     UUID: 5E3B9F60-7C12-4D0E-A9B4-1F2C3D4E5F02
                     Name: LaunchAtLogin
           Developer Name: Serhiy Mytrovtsiy
          Team Identifier: RP2S87B72W
                     Type: login item (0x4)
                    Flags: [  ] (0)
              Disposition: [enabled, allowed, visible, notified] (0xb)
               Identifier: 4.eu.exelban.Stats.LaunchAtLogin
                      URL: Contents/Library/LoginItems/LaunchAtLogin.app/
               Generation: 2
        Bundle Identifier: eu.exelban.Stats.LaunchAtLogin
        Parent Identifier: 2.eu.exelban.Stats

     #3:
                     UUID: 9A8B7C6D-5E4F-4321-8765-0FEDCBA98703
                     Name: WhatsApp
           Developer Name: WhatsApp Inc.
          Team Identifier: 57T9237FN3
                     Type: login item (0x4)
                    Flags: [  ] (0)
              Disposition: [disabled, allowed, visible, not notified] (0x2)
               Identifier: 4.net.whatsapp.WhatsApp
                      URL: file:///Applications/WhatsApp.app/
               Generation: 7
        Bundle Identifier: net.whatsapp.WhatsApp

     #4:
                     UUID: 11223344-5566-4778-899A-ABBCCDDEEF04
                     Name: GoogleUpdater
           Developer Name: Google LLC
          Team Identifier: EQHXZ8M8AV
                     Type: legacy agent (0x10008)
                    Flags: [ legacy ] (0x1)
              Disposition: [disabled, allowed, visible, notified] (0xa)
               Identifier: 8.com.google.GoogleUpdater.wake
                      URL: file:///Users/tester/Library/LaunchAgents/com.google.GoogleUpdater.wake.plist
          Executable Path: /Users/tester/Library/Application Support/Google/GoogleUpdater/Current/GoogleUpdater.app/Contents/MacOS/GoogleUpdater
               Generation: 3
        Assoc. Bundle IDs: [com.google.GoogleUpdater ]
        Parent Identifier: Google LLC

     #5:
                     UUID: 0F0E0D0C-0B0A-4908-8706-050403020105
                     Name: Old Tool
           Developer Name: (null)
                     Type: login item (0x4)
                    Flags: [  ] (0)
              Disposition: [enabled, allowed, visible, notified] (0xb)
               Identifier: 4.com.example.oldtool
                      URL: file:///Applications/Old%20Tool.app/
               Generation: 1
        Bundle Identifier: com.example.oldtool

    """
}
