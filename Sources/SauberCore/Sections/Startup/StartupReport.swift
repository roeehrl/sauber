import Foundation

/// What kind of thing starts on its own.
public enum StartupKind: String, Codable, Sendable, CaseIterable {
    /// An app or a helper that opens when you log in.
    case loginItem
    /// A launchd job that runs in your account.
    case launchAgent
    /// A launchd job that runs for the whole Mac, as root.
    case launchDaemon

    public var title: String {
        switch self {
        case .loginItem: "Login item"
        case .launchAgent: "Launch agent"
        case .launchDaemon: "Launch daemon"
        }
    }
}

/// Where an item is defined.
public enum StartupSource: String, Codable, Sendable {
    /// ~/Library/LaunchAgents
    case userAgents
    /// /Library/LaunchAgents
    case sharedAgents
    /// /Library/LaunchDaemons
    case daemons
    /// Inside an app: Contents/Library/LoginItems, LaunchAgents or LaunchDaemons.
    case appBundle
    /// Only in the system's record of login and background items.
    case systemRecord
}

/// Who signed the program an item runs.
public enum StartupSigning: Codable, Sendable, Equatable {
    /// Apple's own software.
    case apple
    /// A developer's certificate. `name` is "Google LLC"; `team` is the Apple team ID.
    case developer(name: String, team: String?)
    /// Signed on the Mac it was built on, without a developer certificate.
    case adHoc
    case unsigned
    /// Signed once, but the file was changed afterwards.
    case broken
    /// The program is not on the disk.
    case missing
    /// The signature could not be read.
    case unknown

    /// The value beside "Signed by" in the inspector.
    public var signedBy: String {
        switch self {
        case .apple: "Apple"
        case .developer(let name, _): name
        case .adHoc: "No one (signed locally)"
        case .unsigned: "No one"
        case .broken: "Broken signature"
        case .missing: "Program is missing"
        case .unknown: "Not checked"
        }
    }

    /// A few words after the kind in the inspector's heading: "Launch agent · unsigned".
    public var word: String {
        switch self {
        case .apple: "Apple"
        case .developer(let name, _): name
        case .adHoc: "signed locally"
        case .unsigned: "unsigned"
        case .broken: "broken signature"
        case .missing: "program missing"
        case .unknown: "not checked"
        }
    }

    /// Signed by Apple or by a developer certificate that still matches the file.
    public var isTrusted: Bool {
        switch self {
        case .apple, .developer: true
        default: false
        }
    }
}

/// How an item is turned off and on.
public enum StartupControl: String, Codable, Sendable {
    /// Sauber does it with `launchctl disable|enable gui/<uid>/<label>`.
    case launchctl
    /// A system daemon: the root helper does it.
    case helper
    /// macOS lets only the user change it, in System Settings, Login Items.
    case systemSettings
    /// Apple's or Sauber's own. Never changed.
    case locked
}

/// How an item last ended.
public struct StartupExit: Codable, Sendable, Equatable {
    /// The exit status launchd recorded. Negative: the signal that stopped it.
    public var code: Int
    /// When, where that is known.
    public var date: Date?

    public init(code: Int, date: Date? = nil) {
        self.code = code
        self.date = date
    }
}

/// One thing that starts without being asked.
public struct StartupItem: Codable, Sendable, Identifiable, Equatable {
    /// Stable between scans: the kind and the label.
    public var id: String
    /// The launchd label, or the bundle ID of a login item.
    public var label: String
    public var name: String
    /// The line under the name: "Tailscale Inc.", "Unsigned shell script".
    public var vendor: String
    public var kind: StartupKind
    public var source: StartupSource
    /// The property list or the app that defines it, as a full path.
    public var path: String?
    /// The same, as Sauber shows it: "~/Library/LaunchAgents/local.backup-sync.plist".
    public var displayPath: String
    /// When the property list (or the app) was created.
    public var added: Date?
    public var isOn: Bool
    /// Not there at the last scan.
    public var isNew: Bool
    /// The program launchd starts, as a full path.
    public var program: String?
    public var arguments: [String]
    /// The command as text: "/bin/zsh ~/bin/backup-sync.sh".
    public var runs: String
    /// "Every 30 minutes", "At login".
    public var when: String
    public var signing: StartupSigning
    public var isRunning: Bool
    public var lastExit: StartupExit?
    public var control: StartupControl
    /// Only launch agents in ~/Library/LaunchAgents can be removed.
    public var canRemove: Bool
    /// The app the item belongs to, as a full path, when it has one.
    public var appPath: String?
    /// It hands a command to an interpreter ("sh -c …") instead of running a file, so the
    /// signature is the interpreter's and says nothing about the item.
    public var runsCommand: Bool
    /// "Sauber's read": a short sentence about what this is and what to do with it.
    public var read: String
    /// Two letters that stand in for an icon when the item has no app.
    public var monogram: String
    /// Which of the four neutral fills the stand-in icon uses, 0 to 3.
    public var tone: Int

    public init(
        id: String, label: String, name: String, vendor: String, kind: StartupKind, source: StartupSource,
        path: String? = nil, displayPath: String = "", added: Date? = nil, isOn: Bool = true, isNew: Bool = false,
        program: String? = nil, arguments: [String] = [], runs: String = "", when: String = "",
        signing: StartupSigning = .unknown, isRunning: Bool = false, lastExit: StartupExit? = nil,
        control: StartupControl = .systemSettings, canRemove: Bool = false, appPath: String? = nil,
        runsCommand: Bool = false, read: String = "", monogram: String = "", tone: Int = 0
    ) {
        self.id = id
        self.label = label
        self.name = name
        self.vendor = vendor
        self.kind = kind
        self.source = source
        self.path = path
        self.displayPath = displayPath
        self.added = added
        self.isOn = isOn
        self.isNew = isNew
        self.program = program
        self.arguments = arguments
        self.runs = runs
        self.when = when
        self.signing = signing
        self.isRunning = isRunning
        self.lastExit = lastExit
        self.control = control
        self.canRemove = canRemove
        self.appPath = appPath
        self.runsCommand = runsCommand
        self.read = read
        self.monogram = monogram
        self.tone = tone
    }

    public static func makeID(_ kind: StartupKind, _ label: String) -> String {
        "\(kind.rawValue):\(label)"
    }
}

/// What a scan of this section found.
public struct StartupReport: SectionReport {
    public static let section = SectionID.startup
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?
    /// Opens at login.
    public var loginItems: [StartupItem]
    /// Runs in the background: launch agents and launch daemons.
    public var backgroundItems: [StartupItem]
    /// False when the system's record of login items could not be read (no helper tool).
    public var loginItemsRead: Bool
    /// What the scan could not look at, in plain words.
    public var notes: [String]
    /// When the scan ran. Dates in the lists are shown relative to it.
    public var scannedAt: Date

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
        self.loginItems = []
        self.backgroundItems = []
        self.loginItemsRead = true
        self.notes = []
        self.scannedAt = Date()
    }

    /// A report of these items. The totals, the headline and the flag are worked out.
    public init(
        loginItems: [StartupItem], backgroundItems: [StartupItem], loginItemsRead: Bool = true,
        notes: [String] = [], scannedAt: Date = Date()
    ) {
        self.totals = .zero
        self.headline = ""
        self.attention = nil
        self.loginItems = loginItems
        self.backgroundItems = backgroundItems
        self.loginItemsRead = loginItemsRead
        self.notes = notes
        self.scannedAt = scannedAt
        refresh()
    }

    public var items: [StartupItem] { loginItems + backgroundItems }
    public var newCount: Int { items.filter(\.isNew).count }

    public func item(_ id: String) -> StartupItem? {
        items.first { $0.id == id }
    }

    /// The figure at the top of the screen: "14 items".
    public var figure: String {
        Self.count(items.count, "item")
    }

    /// The sentence beside the figure.
    public var summary: String {
        let login = loginItems.count, back = backgroundItems.count, new = newCount
        guard login + back > 0 else {
            return loginItemsRead
                ? "start on their own. Nothing opens at login or runs in the background."
                : "found. Login items could not be read without the helper tool."
        }
        let loginPart = "\(login) \(login == 1 ? "opens" : "open") at login"
        let backPart = "\(back) \(back == 1 ? "runs" : "run") in the background"
        let newPart = "\(new) \(new == 1 ? "is" : "are") new since the last scan"
        let lead = login + back == 1 ? "starts on its own." : "start on their own."
        if !loginItemsRead, login == 0 {
            return new > 0
                ? "\(lead) \(backPart), and \(newPart). Login items could not be read."
                : "\(lead) \(backPart). Login items could not be read."
        }
        return new > 0 ? "\(lead) \(loginPart), \(backPart), and \(newPart)." : "\(lead) \(loginPart) and \(backPart)."
    }

    /// Turns an item on or off in the lists.
    public mutating func setOn(_ id: String, _ on: Bool) {
        if let i = loginItems.firstIndex(where: { $0.id == id }) { loginItems[i].isOn = on }
        if let i = backgroundItems.firstIndex(where: { $0.id == id }) { backgroundItems[i].isOn = on }
    }

    /// Takes an item out of the lists and brings the totals up to date.
    public mutating func remove(_ id: String) {
        loginItems.removeAll { $0.id == id }
        backgroundItems.removeAll { $0.id == id }
        refresh()
    }

    /// Works out the totals, the headline and the flag from the lists.
    public mutating func refresh() {
        let count = items.count, new = newCount
        totals = SectionTotals(foundBytes: 0, safeBytes: 0, reviewBytes: 0, items: count)
        headline = switch count {
        case 0: loginItemsRead ? "Nothing runs without asking" : "Login items could not be read"
        case 1: "1 item runs without asking"
        default: "\(ByteFormat.count(count)) items run without asking"
        }
        attention = new > 0 ? Attention("\(ByteFormat.count(new)) new", tone: .amber) : nil
    }

    static func count(_ n: Int, _ noun: String, _ plural: String? = nil) -> String {
        "\(ByteFormat.count(n)) \(n == 1 ? noun : plural ?? noun + "s")"
    }
}

// MARK: - The sample data in the mockup

public extension StartupReport {
    /// The figures in the mockups: 4 login items, 10 background items, 2 of them new.
    static func demo() -> StartupReport {
        let scanned = demoDate(2026, 12, 26, 9, 41)
        func login(_ letters: String, _ name: String, _ vendor: String, _ bundleID: String, _ team: String,
                   _ added: Date, on: Bool, tone: Int) -> StartupItem {
            let app = "/Applications/\(name).app"
            return StartupItem(
                id: StartupItem.makeID(.loginItem, bundleID), label: bundleID, name: name, vendor: vendor,
                kind: .loginItem, source: .systemRecord, path: app, displayPath: app, added: added, isOn: on,
                program: app, runs: app, when: "At login", signing: .developer(name: vendor, team: team),
                isRunning: on, control: .systemSettings, appPath: app,
                read: on
                    ? "\(name) opens when you log in. \(StartupRead.signedBy(vendor)) Turn it off in System Settings if you would rather open it yourself."
                    : "\(name) is set up to open at login but is turned off, so it only opens when you open it. \(StartupRead.signedBy(vendor))",
                monogram: letters, tone: tone)
        }
        func job(_ letters: String, _ name: String, _ vendor: String, _ kind: StartupKind, _ label: String,
                 _ added: Date, tone: Int, source: StartupSource, program: String, arguments: [String] = [],
                 when: String, signing: StartupSigning, read: String, on: Bool = true, new: Bool = false,
                 running: Bool = true, exit: StartupExit? = nil) -> StartupItem {
            let folder = switch source {
            case .userAgents: "/Users/you/Library/LaunchAgents"
            case .sharedAgents: "/Library/LaunchAgents"
            default: "/Library/LaunchDaemons"
            }
            let path = "\(folder)/\(label).plist"
            let shown = path.replacingOccurrences(of: "/Users/you", with: "~")
            let runs = ([program] + arguments).map { $0.replacingOccurrences(of: "/Users/you", with: "~") }
                .joined(separator: " ")
            return StartupItem(
                id: StartupItem.makeID(kind, label), label: label, name: name, vendor: vendor, kind: kind,
                source: source, path: path, displayPath: shown, added: added, isOn: on, isNew: new,
                program: program, arguments: arguments, runs: runs, when: when, signing: signing,
                isRunning: running, lastExit: exit, control: kind == .launchDaemon ? .helper : .launchctl,
                canRemove: source == .userAgents, read: read, monogram: letters, tone: tone)
        }

        let loginItems = [
            login("St", "Stats", "Serhiy Mytrovtsiy", "eu.exelban.Stats", "RP2S87B72W", demoDate(2025, 3, 14), on: true, tone: 0),
            login("Ts", "Tailscale", "Tailscale Inc.", "io.tailscale.ipn.macsys", "W5364U7YZB", demoDate(2024, 11, 8), on: true, tone: 1),
            login("Cg", "ChatGPT", "OpenAI", "com.openai.chat", "2DC432GLL2", demoDate(2025, 6, 3), on: true, tone: 2),
            login("Wa", "WhatsApp", "WhatsApp Inc.", "net.whatsapp.WhatsApp", "57T9237FN3", demoDate(2025, 1, 21), on: false, tone: 3),
        ]

        let homebrew = "A service you started with Homebrew. Turning it off here stops it, the same as brew services stop."
        let backgroundItems = [
            job("bs", "backup-sync", "Unsigned shell script", .launchAgent, "local.backup-sync",
                demoDate(2026, 12, 12), tone: 3, source: .userAgents, program: "/bin/zsh",
                arguments: ["/Users/you/bin/backup-sync.sh"], when: "Every 30 minutes", signing: .unsigned,
                read: "A script on a timer, added two weeks ago. Unsigned is normal for something you wrote yourself. If you do not recognise it, turn it off and look at the script before removing it.",
                new: true, running: false, exit: StartupExit(code: 0, date: scanned.addingTimeInterval(-14 * 60))),
            job("Sp", "Seat Planner Helper", "Northfield Software", .launchDaemon, "com.northfield.seatplanner.helper",
                demoDate(2026, 12, 20), tone: 2, source: .daemons,
                program: "/Library/PrivilegedHelperTools/com.northfield.seatplanner.helper",
                when: "When Seat Planner asks for it", signing: .developer(name: "Northfield Software", team: "8N4F2KQ7LD"),
                read: "New since the last scan. It is signed by Northfield Software, so it most likely came with an app you installed or updated recently. It runs as root. Turn it off if you did not expect it.",
                new: true, running: false, exit: StartupExit(code: 0)),
            job("Gu", "Google Updater", "Google LLC", .launchAgent, "com.google.GoogleUpdater.wake",
                demoDate(2025, 2, 11), tone: 1, source: .userAgents,
                program: "/Users/you/Library/Application Support/Google/GoogleUpdater/Current/GoogleUpdater.app/Contents/MacOS/GoogleUpdater",
                arguments: ["--wake-all"], when: "Every hour", signing: .developer(name: "Google LLC", team: "EQHXZ8M8AV"),
                read: "Keeps Google's apps up to date in the background. With it off, they update only while they are open.",
                running: false, exit: StartupExit(code: 0)),
            job("Pg", "postgresql@17", "Homebrew service", .launchAgent, "homebrew.mxcl.postgresql@17",
                demoDate(2025, 5, 19), tone: 0, source: .userAgents,
                program: "/opt/homebrew/opt/postgresql@17/bin/postgres",
                arguments: ["-D", "/opt/homebrew/var/postgresql@17"], when: "At login, and kept running",
                signing: .adHoc, read: homebrew),
            job("Co", "Colima (default)", "Homebrew service", .launchAgent, "homebrew.mxcl.colima",
                demoDate(2025, 8, 4), tone: 1, source: .userAgents, program: "/opt/homebrew/opt/colima/bin/colima",
                arguments: ["start", "-f"], when: "At login, and kept running", signing: .adHoc, read: homebrew),
            job("Ar", "GitHub Actions runner", "GitHub", .launchAgent, "actions.runner.you-rowing-trainer.mac-1",
                demoDate(2025, 9, 16), tone: 2, source: .userAgents, program: "/Users/you/actions-runner/runsvc.sh",
                when: "At login", signing: .unsigned,
                read: "A self-hosted GitHub Actions runner. It waits for jobs from your repository and runs them on this Mac."),
            job("Td", "tailscaled", "Tailscale Inc.", .launchDaemon, "com.tailscale.tailscaled",
                demoDate(2024, 11, 8), tone: 3, source: .daemons, program: "/usr/local/bin/tailscaled",
                when: "At startup, and kept running", signing: .developer(name: "Tailscale Inc.", team: "W5364U7YZB"),
                read: "Runs for the whole Mac, as root. It is signed by Tailscale Inc. It usually belongs to an app that needs to do something your account cannot."),
            job("Sh", "Stats SMC Helper", "Serhiy Mytrovtsiy", .launchDaemon, "eu.exelban.Stats.SMC.Helper",
                demoDate(2025, 3, 14), tone: 0, source: .daemons,
                program: "/Library/PrivilegedHelperTools/eu.exelban.Stats.SMC.Helper",
                when: "When Stats asks for it", signing: .developer(name: "Serhiy Mytrovtsiy", team: "RP2S87B72W"),
                read: "Runs for the whole Mac, as root. It is signed by Serhiy Mytrovtsiy. It usually belongs to an app that needs to do something your account cannot.",
                running: false, exit: StartupExit(code: 0)),
            job("Ch", "ChatGPT Helper", "OpenAI", .launchAgent, "com.openai.chat.helper",
                demoDate(2025, 6, 3), tone: 1, source: .sharedAgents,
                program: "/Applications/ChatGPT.app/Contents/Helpers/ChatGPTHelper",
                when: "At login", signing: .developer(name: "OpenAI", team: "2DC432GLL2"),
                read: "Runs in your account. It is signed by OpenAI. Turning it off keeps the app; the app may only lose what this does in the background."),
            job("Re", "redis", "Homebrew service", .launchAgent, "homebrew.mxcl.redis",
                demoDate(2025, 10, 27), tone: 2, source: .userAgents, program: "/opt/homebrew/opt/redis/bin/redis-server",
                arguments: ["/opt/homebrew/etc/redis.conf"], when: "At login, and kept running", signing: .adHoc,
                read: homebrew, on: false, running: false),
        ]
        return StartupReport(loginItems: loginItems, backgroundItems: backgroundItems, scannedAt: scanned)
    }

    /// A date in the sample data, in this Mac's time zone, so it reads the same everywhere.
    private static func demoDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        var c = DateComponents()
        c.year = year
        c.month = month
        c.day = day
        c.hour = hour
        c.minute = minute
        return Calendar(identifier: .gregorian).date(from: c) ?? Date(timeIntervalSince1970: 1_798_000_000)
    }
}
