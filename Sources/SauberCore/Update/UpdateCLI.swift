import Darwin
import Foundation

/// `sauber update`: looks for a newer release and installs it, with the same four checks
/// as the app.
///
///     sauber update            ask GitHub, and offer to install a newer release
///     sauber update --check    only say whether there is one
///     sauber update --yes      install without asking
///     sauber update --json     the answer as JSON (implies --check)
public enum UpdateCLI {
    public static let usage = """
        usage: sauber update [--check] [--yes] [--json]

          --check   only report whether a newer release exists
          --yes     do not ask for confirmation
          --json    output JSON (implies --check)
        """

    /// Where the command writes and how it asks. Tests replace all three.
    public struct Console: Sendable {
        public var out: @Sendable (String) -> Void
        public var err: @Sendable (String) -> Void
        /// Asks a yes-or-no question. Nil means there is nobody to ask (not a terminal).
        public var confirm: @Sendable (String) -> Bool?

        public init(
            out: @escaping @Sendable (String) -> Void, err: @escaping @Sendable (String) -> Void,
            confirm: @escaping @Sendable (String) -> Bool?
        ) {
            self.out = out
            self.err = err
            self.confirm = confirm
        }

        public static let standard = Console(
            out: { print($0) },
            err: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) },
            confirm: { question in
                guard isatty(STDIN_FILENO) == 1 else { return nil }
                print("\(question) [y/N] ", terminator: "")
                let answer = (readLine() ?? "").trimmingCharacters(in: .whitespaces).lowercased()
                return answer == "y" || answer == "yes"
            })
    }

    /// `sauber update [--check] [--yes] [--json]`. Returns the exit status.
    public static func run(arguments: [String], context: AppContext) async -> Int32 {
        await run(arguments: arguments, updater: Updater(context: context), console: .standard)
    }

    public static func run(arguments: [String], updater: Updater, console: Console) async -> Int32 {
        var check = false, yes = false, json = false
        for argument in arguments {
            switch argument {
            case "--check": check = true
            case "--yes", "-y": yes = true
            case "--json": json = true
            case "--help", "-h":
                console.out(usage)
                return 0
            default:
                console.err("sauber update: unknown argument \(argument)\n\(usage)")
                return 2
            }
        }

        let current = updater.parts.currentVersion
        let status: UpdateStatus
        do {
            status = try await updater.checkNow()
        } catch {
            console.err("Could not check for updates: \(UpdateError.text(error))")
            if (error as? UpdateError)?.wantsToken == true {
                console.err("Store the token in Sauber's Settings, Updates, or sign in with GitHub's own tool: gh auth login")
            }
            return 1
        }
        let release = status.release

        if json {
            let answer: [String: Any] = [
                "current": current, "latest": release.version, "newer": status.isNewer, "url": release.pageURL,
            ]
            let data = try? JSONSerialization.data(
                withJSONObject: answer, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            console.out(data.map { String(decoding: $0, as: UTF8.self) } ?? "{}")
            return 0
        }
        if check {
            if status.isNewer {
                console.out("Sauber \(release.version) is available (you have \(current)): \(release.pageURL)")
            } else {
                console.out("Sauber \(release.version) is the latest release (you have \(current)).")
            }
            return 0
        }
        guard status.isNewer else {
            console.out("You have the latest release (\(current)).")
            return 0
        }
        if let blocker = updater.installBlocker() {
            console.out("Sauber \(release.version) is available (you have \(current)): \(release.pageURL)")
            console.err(blocker.description)
            return 1
        }
        if !yes {
            switch console.confirm("Install Sauber \(release.version) (you have \(current))?") {
            case true?:
                break
            case false?:
                return 0
            case nil:
                console.out("Sauber \(release.version) is available (you have \(current)). Run again with --yes to install it.")
                return 0
            }
        }

        let done: InstalledUpdate
        do {
            done = try await updater.install(release) { event in
                switch event {
                case .check(let step, .passed): console.out("  \(name(step)): passed")
                case .check(let step, .failed(let why)): console.err("  \(name(step)): failed. \(why)")
                case .stage(.downloading): console.out("Downloading Sauber \(release.version)")
                case .stage(.replacing): console.out("Replacing Sauber \(current)")
                default: break
                }
            }
        } catch {
            console.err("Not installed: \(UpdateError.text(error))")
            return 1
        }
        let place = updater.parts.bundle.map { " at \($0.path)" } ?? ""
        console.out("Installed Sauber \(done.to)\(place).")
        console.out("If Sauber is open, quit and reopen it to use the new version.")
        for path in done.leftBehind {
            console.err("Left behind: \(path)")
        }
        return 0
    }

    /// A check as the app's Settings names it.
    public static func name(_ step: UpdateCheckStep) -> String {
        switch step {
        case .releaseSignature: L("Release signature")
        case .checksum: L("Checksum")
        case .developer: L("Apple developer")
        case .notarization: L("Notarization")
        }
    }
}
