import Foundation

/// A background job Sauber recognises by its label, with a name people know it by.
public struct KnownStartupOrigin: Sendable, Equatable {
    public var id: String
    /// Labels that start with one of these belong to it.
    public var labelPrefixes: [String]
    /// The line under the name. Nil: use whoever signed the program.
    public var vendor: String?
    /// What it is and what turning it off does.
    public var read: String

    /// The origins Sauber knows. Rules as data: add one here, nothing else changes.
    public static let all: [KnownStartupOrigin] = [
        KnownStartupOrigin(
            id: "homebrew", labelPrefixes: ["homebrew.mxcl."], vendor: "Homebrew service",
            read: "A service you started with Homebrew. Turning it off here stops it, the same as brew services stop."),
        KnownStartupOrigin(
            id: "github-runner", labelPrefixes: ["actions.runner."], vendor: "GitHub",
            read: "A self-hosted GitHub Actions runner. It waits for jobs from your repository and runs them on this Mac."),
        KnownStartupOrigin(
            id: "google-updater", labelPrefixes: ["com.google.GoogleUpdater", "com.google.keystone"], vendor: nil,
            read: "Keeps Google's apps up to date in the background. With it off, they update only while they are open."),
        KnownStartupOrigin(
            id: "microsoft-autoupdate", labelPrefixes: ["com.microsoft.update.", "com.microsoft.autoupdate."], vendor: nil,
            read: "Keeps Microsoft's apps up to date in the background. With it off, they update only when you ask them to."),
    ]

    public static func matching(_ label: String) -> KnownStartupOrigin? {
        all.first { origin in origin.labelPrefixes.contains { label.hasPrefix($0) } }
    }

    /// The name the item goes by.
    public func name(for label: String) -> String {
        switch id {
        case "homebrew":
            // "homebrew.mxcl.postgresql@17" → "postgresql@17"
            return String(label.dropFirst("homebrew.mxcl.".count))
        case "github-runner":
            // "actions.runner.<owner>-<repository>.<runner>"
            let runner = label.split(separator: ".").dropFirst(3).joined(separator: ".")
            return runner.isEmpty ? "GitHub Actions runner" : "GitHub Actions runner (\(runner))"
        case "google-updater": return "Google Updater"
        case "microsoft-autoupdate": return "Microsoft AutoUpdate"
        default: return StartupText.name(fromLabel: label)
        }
    }
}

/// "Sauber's read": a short, rule-based opinion about one startup item. No guessing beyond
/// what the facts say, and the same facts always give the same words.
public enum StartupRead {
    /// Everything the rules look at.
    public struct Facts: Sendable, Equatable {
        public var name: String
        public var label: String
        public var kind: StartupKind
        public var signing: StartupSigning
        /// The thing that runs is a script, not a compiled program.
        public var isScript = false
        /// It hands a command to an interpreter instead of running a file.
        public var isCommand = false
        /// The interpreter that runs the script or the command: "zsh", "python3".
        public var interpreter: String?
        /// The app a script sits inside, when it sits inside one.
        public var scriptApp: String?
        /// Runs again and again by the clock.
        public var hasTimer = false
        /// launchd restarts it when it stops.
        public var keptRunning = false
        public var isOn = true
        public var isNew = false
        public var added: Date?
        public var control: StartupControl = .launchctl
        public var canRemove = false
        /// One of Sauber's own jobs.
        public var isSaubers = false
        /// Its property list may not be read by this account, and launchd did not say what
        /// it runs either.
        public var isUnreadable = false
        public var known: KnownStartupOrigin?

        public init(name: String, label: String, kind: StartupKind, signing: StartupSigning) {
            self.name = name
            self.label = label
            self.kind = kind
            self.signing = signing
        }
    }

    /// "It is signed by Tailscale Inc." as a whole sentence, without a second full stop
    /// after a name that already ends in one.
    public static func signedBy(_ name: String) -> String {
        "It is signed by \(name)" + (name.hasSuffix(".") ? "" : ".")
    }

    public static func text(_ f: Facts, now: Date) -> String {
        let added = StartupText.age(f.added, now: now).map { ", added \($0)" } ?? ""
        let looksLikeApple = f.label.hasPrefix("com.apple.")

        if f.isSaubers {
            return "This belongs to Sauber. Change it in Sauber's settings, not here."
        }
        if f.isUnreadable {
            return "Only an administrator may read its property list, so Sauber cannot say what it runs. Leave it as it is unless you know what it does."
        }
        if looksLikeApple, f.signing == .apple, !f.isCommand {
            return "Part of macOS, signed by Apple. Sauber leaves Apple's items alone."
        }
        if looksLikeApple, f.signing == .unknown {
            return "It is named like a part of macOS and Sauber could not check who signed it, so it is left alone."
        }
        if looksLikeApple, f.signing == .missing {
            return "It is named like a part of macOS and its program is not on this Mac, so it starts nothing. Sauber leaves it alone."
        }
        if f.signing == .missing {
            let advice = f.canRemove ? " It is safe to remove." : (f.control == .locked ? "" : " You can turn it off.")
            return "Its program is no longer on this Mac, so it fails every time it starts. This is usually what an uninstalled app left behind." + advice
        }
        if looksLikeApple {
            return "It is named like a part of macOS, but Apple did not sign what it runs. That is a common disguise. Turn it off and find out what put it there."
        }
        if f.signing == .broken {
            return "Its signature no longer matches the program: the file changed after it was signed. Turn it off unless you know why."
        }

        if let known = f.known { return known.read }

        if f.kind == .loginItem {
            let signer = f.signing.isTrusted ? " " + signedBy(f.signing.signedBy) : ""
            if !f.isOn {
                return "\(f.name) is set up to open at login but is turned off, so it only opens when you open it.\(signer)"
            }
            return "\(f.name) opens when you log in.\(signer) Turn it off in System Settings if you would rather open it yourself."
        }

        let asRoot = f.kind == .launchDaemon ? ", run as root" : ""
        if f.isCommand {
            let interpreter = f.interpreter ?? "an interpreter"
            return "A command handed straight to \(interpreter)\(asRoot)\(added). There is no program of its own for Sauber to check. If you do not recognise it, turn it off and read the command."
        }
        let look = f.canRemove ? "turn it off and look at the script before removing it." : "turn it off and look at the script."
        switch f.signing {
        case .unsigned, .adHoc:
            if f.isScript {
                let lead = if f.hasTimer {
                    "A script on a timer"
                } else if f.keptRunning {
                    "A script that is kept running"
                } else {
                    f.kind == .launchDaemon ? "A script that runs at startup" : "A script that runs at login"
                }
                if let app = f.scriptApp {
                    return "\(lead)\(asRoot)\(added). It sits inside \(app), so it most likely came with that app. If you no longer use \(app), turn it off."
                }
                return "\(lead)\(asRoot)\(added). Unsigned is normal for something you wrote yourself. If you do not recognise it, \(look)"
            }
            let what = f.signing == .adHoc ? "A program signed on the Mac that built it, not by a developer" : "A program with no signature"
            return "\(what)\(asRoot)\(added). That is normal for something you built or installed with a package manager, and unusual for anything else. If you do not recognise it, turn it off and find out what it is."
        case .developer(let name, _):
            if f.isNew {
                let root = f.kind == .launchDaemon ? " It runs as root." : ""
                return "New since the last scan. It is signed by \(name), so it most likely came with an app you installed or updated recently.\(root) Turn it off if you did not expect it."
            }
            return f.kind == .launchDaemon
                ? "Runs for the whole Mac, as root. \(signedBy(name)) It usually belongs to an app that needs to do something your account cannot."
                : "Runs in your account. \(signedBy(name)) Turning it off keeps the app; the app may only lose what this does in the background."
        case .apple:
            let lead = f.isNew ? "New since the last scan. " : ""
            return "\(lead)It runs a program that is part of macOS, set up by you or by an app\(added). Turn it off if you no longer need it."
        case .unknown, .missing, .broken:
            return "Sauber could not check who signed its program. Leave it as it is unless you know what it does."
        }
    }
}
