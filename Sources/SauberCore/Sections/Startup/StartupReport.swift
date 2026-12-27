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
        case .loginItem: L("Login item")
        case .launchAgent: L("Launch agent")
        case .launchDaemon: L("Launch daemon")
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
        case .adHoc: L("No one (signed locally)")
        case .unsigned: L("No one")
        case .broken: L("Broken signature")
        case .missing: L("Program is missing")
        case .unknown: L("Not checked")
        }
    }

    /// A few words after the kind in the inspector's heading: "Launch agent · unsigned".
    public var word: String {
        switch self {
        case .apple: "Apple"
        case .developer(let name, _): name
        case .adHoc: L("signed locally")
        case .unsigned: L("unsigned")
        case .broken: L("broken signature")
        case .missing: L("program missing")
        case .unknown: L("not checked")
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
    /// The one of `notes` that is about the list of login items, which the screen puts
    /// beside that list.
    public var loginNote: String?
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
        notes: [String] = [], loginNote: String? = nil, scannedAt: Date = Date()
    ) {
        self.totals = .zero
        self.headline = ""
        self.attention = nil
        self.loginItems = loginItems
        self.backgroundItems = backgroundItems
        self.loginItemsRead = loginItemsRead
        self.notes = notes
        self.loginNote = loginNote
        self.scannedAt = scannedAt
        refresh()
    }

    public var items: [StartupItem] { loginItems + backgroundItems }
    public var newCount: Int { items.filter(\.isNew).count }

    public func item(_ id: String) -> StartupItem? {
        items.first { $0.id == id }
    }

    /// The figure at the top of the screen: "14 items".
    public var figure: String { opening.figure }

    /// The figure and the words that carry on from it: "14 items" and "start on their own."
    /// They are one text, so that a language can make the verb agree with the number. The
    /// line break in it is where the screen parts the big figure from the sentence.
    private var opening: (figure: String, lead: String) {
        let count = items.count
        let text = count == 0 && !loginItemsRead ? L("\(count) items\nfound.") : L("\(count) items\nstart on their own.")
        guard let cut = text.firstIndex(of: "\n") else { return (L("\(count) items"), text) }
        return (String(text[..<cut]), String(text[text.index(after: cut)...]))
    }

    /// The sentence beside the figure.
    public var summary: String {
        let login = loginItems.count, back = backgroundItems.count, new = newCount
        let lead = opening.lead
        guard login + back > 0 else {
            return lead + Localization.gap + (loginItemsRead ? L("Nothing opens at login or runs in the background.") : StartupText.loginItemsUnread)
        }
        let loginPart = L("\(login) open at login")
        let backPart = L("\(back) run in the background")
        let newPart = L("\(new) are new since the last scan")
        if !loginItemsRead, login == 0 {
            let counts = new > 0 ? L("\(backPart), and \(newPart).") : L("\(backPart).")
            return lead + Localization.gap + counts + Localization.gap + L("Login items could not be read.")
        }
        return lead + Localization.gap + (new > 0 ? L("\(loginPart), \(backPart), and \(newPart).") : L("\(loginPart) and \(backPart)."))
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
        headline = if count == 0 {
            loginItemsRead ? L("Nothing runs without asking") : L("Login items could not be read")
        } else {
            L("\(count) items run without asking")
        }
        attention = new > 0 ? Attention(L("\(new) new"), tone: .amber) : nil
    }
}

// MARK: - The sample data

public extension StartupReport {
    /// An ordinary Mac: 4 login items and 7 background items, 2 of them new. The apps at
    /// login are ones many Macs have; the two new items and most of the others are invented.
    static func demo() -> StartupReport {
        let scanned = demoDate(2026, 12, 26, 9, 41)
        func login(_ letters: String, _ name: String, _ vendor: String, _ bundleID: String, _ team: String,
                   _ added: Date, on: Bool, tone: Int) -> StartupItem {
            let app = "/Applications/\(name).app"
            return StartupItem(
                id: StartupItem.makeID(.loginItem, bundleID), label: bundleID, name: name, vendor: vendor,
                kind: .loginItem, source: .systemRecord, path: app, displayPath: app, added: added, isOn: on,
                program: app, runs: app, when: L("At login"), signing: .developer(name: vendor, team: team),
                isRunning: on, control: .systemSettings, appPath: app,
                read: on
                    ? L("\(name) opens when you log in.") + Localization.gap + StartupRead.signedBy(vendor) + Localization.gap + L("Turn it off in System Settings if you would rather open it yourself.")
                    : L("\(name) is set up to open at login but is turned off, so it only opens when you open it.") + Localization.gap + StartupRead.signedBy(vendor),
                monogram: letters, tone: tone)
        }
        func job(_ letters: String, _ name: String, _ vendor: String, _ kind: StartupKind, _ label: String,
                 _ added: Date, tone: Int, source: StartupSource, program: String, arguments: [String] = [],
                 when: String, signing: StartupSigning, read: String, on: Bool = true, new: Bool = false,
                 running: Bool = true, exit: StartupExit? = nil, app: String? = nil) -> StartupItem {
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
                canRemove: source == .userAgents, appPath: app, read: read, monogram: letters, tone: tone)
        }

        let loginItems = [
            login("Wa", "WhatsApp", "WhatsApp Inc.", "net.whatsapp.WhatsApp", "57T9237FN3", demoDate(2025, 3, 14), on: true, tone: 0),
            login("Re", "Rectangle", "Ryan Hanson", "com.knollsoft.Rectangle", "XSYZ3E4B7D", demoDate(2024, 11, 8), on: true, tone: 1),
            login("St", "Stats", "Serhiy Mytrovtsiy", "eu.exelban.Stats", "RP2S87B72W", demoDate(2025, 6, 3), on: true, tone: 2),
            login("Ch", "Google Chrome", "Google LLC", "com.google.Chrome", "EQHXZ8M8AV", demoDate(2025, 1, 21), on: false, tone: 3),
        ]

        func daemonRead(_ vendor: String) -> String {
            L("Runs for the whole Mac, as root.") + Localization.gap + StartupRead.signedBy(vendor) + Localization.gap + L("It usually belongs to an app that needs to do something your account cannot.")
        }
        func agentRead(_ vendor: String) -> String {
            L("Runs in your account.") + Localization.gap + StartupRead.signedBy(vendor) + Localization.gap + L("Turning it off keeps the app; the app may only lose what this does in the background.")
        }
        let backgroundItems = [
            job("Fv", "Free Video Converter", L("Unsigned shell script"), .launchAgent, "com.freevideoconverter.update",
                demoDate(2026, 12, 12), tone: 3, source: .userAgents, program: "/bin/zsh",
                arguments: ["/Users/you/Library/FreeVideoConverter/update.sh"], when: L("Every \(30) minutes"), signing: .unsigned,
                read: L("A script on a timer, added \(L("two weeks ago")).") + Localization.gap + L("Unsigned is normal for something you wrote yourself. If you do not recognise it, turn it off and look at the script before removing it."),
                new: true, running: false, exit: StartupExit(code: 0, date: scanned.addingTimeInterval(-14 * 60))),
            job("Pb", "Pixelbarn Helper", "Pixelbarn", .launchDaemon, "com.pixelbarn.photo.helper",
                demoDate(2026, 12, 20), tone: 2, source: .daemons,
                program: "/Library/PrivilegedHelperTools/com.pixelbarn.photo.helper",
                when: L("When Pixelbarn asks for it"), signing: .developer(name: "Pixelbarn", team: "8N4F2KQ7LD"),
                read: L("New since the last scan.") + Localization.gap + L("It is signed by \("Pixelbarn"), so it most likely came with an app you installed or updated recently.") + Localization.gap + L("It runs as root.") + Localization.gap + L("Turn it off if you did not expect it."),
                new: true, running: false, exit: StartupExit(code: 0)),
            job("Gu", "Google Updater", "Google LLC", .launchAgent, "com.google.GoogleUpdater.wake",
                demoDate(2025, 2, 11), tone: 1, source: .userAgents,
                program: "/Users/you/Library/Application Support/Google/GoogleUpdater/Current/GoogleUpdater.app/Contents/MacOS/GoogleUpdater",
                arguments: ["--wake-all"], when: L("Every \(1) hours"), signing: .developer(name: "Google LLC", team: "EQHXZ8M8AV"),
                read: L("Keeps Google's apps up to date in the background. With it off, they update only while they are open."),
                running: false, exit: StartupExit(code: 0)),
            job("Cs", "Cloudkeep Sync", "Cloudkeep", .launchAgent, "com.cloudkeep.sync.agent",
                demoDate(2025, 3, 14), tone: 0, source: .sharedAgents,
                program: "/Applications/Cloudkeep.app/Contents/Helpers/CloudkeepSync",
                when: L("At login, and kept running"), signing: .developer(name: "Cloudkeep", team: "4C7L0UDK3P"),
                read: agentRead("Cloudkeep")),
            job("Sh", "Stats SMC Helper", "Serhiy Mytrovtsiy", .launchDaemon, "eu.exelban.Stats.SMC.Helper",
                demoDate(2025, 6, 3), tone: 1, source: .daemons,
                program: "/Library/PrivilegedHelperTools/eu.exelban.Stats.SMC.Helper",
                when: L("When Stats asks for it"), signing: .developer(name: "Serhiy Mytrovtsiy", team: "RP2S87B72W"),
                read: daemonRead("Serhiy Mytrovtsiy"), running: false, exit: StartupExit(code: 0), app: "/Applications/Stats.app"),
            job("Im", "Inkjet Status Monitor", "Brightleaf Printers", .launchDaemon, "com.brightleaf.inkjet.monitor",
                demoDate(2025, 8, 4), tone: 2, source: .daemons,
                program: "/Library/Application Support/Brightleaf/InkjetMonitor",
                when: L("At startup, and kept running"), signing: .developer(name: "Brightleaf Printers", team: "3BR1GHTL9F"),
                read: daemonRead("Brightleaf Printers")),
            job("Rh", "Roundtable Helper", "Roundtable", .launchAgent, "com.roundtable.meet.helper",
                demoDate(2025, 10, 27), tone: 3, source: .userAgents,
                program: "/Applications/Roundtable.app/Contents/Helpers/RoundtableHelper",
                when: L("At login"), signing: .developer(name: "Roundtable", team: "2R0UNDT8BL"),
                read: agentRead("Roundtable"),
                on: false, running: false),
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
