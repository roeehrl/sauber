import Darwin
import Foundation

/// Finds everything that starts on its own: launchd property lists in the three Library
/// folders, login and background items from the system's record, and items bundled inside
/// apps. It only reads. The one file it writes is its own note of what it has seen before.
public struct StartupScanner: Sendable {
    public let context: AppContext
    let system: StartupSystem
    /// Whether the user sees what this scan finds. The weekly scan has nobody watching, so
    /// what it finds is still new the next time the user looks.
    let isWatched: Bool

    public init(context: AppContext, isWatched: Bool = true) {
        self.init(context: context, system: .live(context.env), isWatched: isWatched)
    }

    /// With a stand-in for launchd and code signatures, for tests.
    public init(context: AppContext, system: StartupSystem, isWatched: Bool = true) {
        self.context = context
        self.system = system
        self.isWatched = isWatched
    }

    /// The folders launchd reads property lists from, apart from Apple's own in /System.
    static let launchdFolders: [(path: String, kind: StartupKind, source: StartupSource)] = [
        ("~/Library/LaunchAgents", .launchAgent, .userAgents),
        ("/Library/LaunchAgents", .launchAgent, .sharedAgents),
        ("/Library/LaunchDaemons", .launchDaemon, .daemons),
    ]

    /// Where apps are looked for, to find the items they carry inside them.
    static let appFolders = ["/Applications", "/Applications/Utilities", "~/Applications"]

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> StartupReport {
        if context.isDemo { return .demo() }
        let env = context.env
        let now = env.now()
        var notes: [String] = []
        var unread: Set<StartupKind> = []

        progress(L("Asking launchd what is turned off"))
        let launchd = await LaunchdSnapshot.read(system)
        if !launchd.answered {
            notes.append(context.env.edition.has(.startupControl)
                ? L("launchd could not be asked, so the switches show what the files say.")
                : L("The list is read from the files: an app of the App Store cannot ask launchd what is running."))
        }

        progress(L("Login items"))
        let dump = await backgroundItemRecords()
        let records = dump?.filter(\.isUnderstood)
        // Entries of the system's record that Sauber can make nothing of are counted and
        // said out loud: the list would otherwise look complete when it is not.
        var lost = (dump?.count ?? 0) - (records?.count ?? 0)
        if records == nil {
            unread.insert(.loginItem)
            notes.append(StartupText.loginItemsUnread)
        }
        let index = RecordIndex(records ?? [])

        progress(L("Launch agents and daemons"))
        var found: [Found] = []
        var seen = Set<String>()
        // The same label in two places is one job to launchd: the first place found stands.
        func add(_ item: Found) {
            if seen.insert(StartupItem.makeID(item.kind, item.label)).inserted { found.append(item) }
        }

        for folder in Self.launchdFolders {
            let directory = env.expand(folder.path)
            guard FSScan.exists(directory) else { continue }
            guard FSScan.isReadable(directory) else {
                unread.insert(folder.kind)
                notes.append(L("\(env.display(directory)) could not be read."))
                continue
            }
            for file in propertyLists(in: directory) {
                switch LaunchdJob.read(file) {
                case .job(let job):
                    add(Found(kind: folder.kind, source: folder.source, label: job.label, definition: file, job: job,
                              record: index.job(job.label, folder.kind)))
                case .unreadable:
                    // Some installers leave a daemon's file readable by root only. launchd
                    // still says what it runs.
                    let label = file.deletingPathExtension().lastPathComponent
                    let job = await jobFromLaunchd(label: label, kind: folder.kind, file: file)
                    add(Found(kind: folder.kind, source: folder.source, label: label, definition: file, job: job,
                              record: index.job(label, folder.kind), unreadable: true))
                case .notAJob:
                    continue
                }
            }
        }

        progress(L("Items inside apps"))
        for app in apps() {
            let library = app.appendingPathComponent("Contents/Library")
            guard FSScan.isFolder(library) else { continue }

            for helper in FSScan.children(library.appendingPathComponent("LoginItems")).sorted(by: byPath)
            where helper.pathExtension == "app" {
                guard let bundleID = bundleIdentifier(of: helper) else { continue }
                let record = index.loginItem(bundleID)
                // An embedded helper is only a login item once its app has registered it.
                guard record != nil || launchd.knows(bundleID, .launchAgent) else { continue }
                add(Found(kind: .loginItem, source: .appBundle, label: bundleID, definition: helper, app: app, record: record))
            }
            for (folder, kind) in [("LaunchAgents", StartupKind.launchAgent), ("LaunchDaemons", .launchDaemon)] {
                for file in propertyLists(in: library.appendingPathComponent(folder)) {
                    guard case .job(let job) = LaunchdJob.read(file) else { continue }
                    let record = index.job(job.label, kind)
                    guard record != nil || launchd.knows(job.label, kind) else { continue }
                    add(Found(kind: kind, source: .appBundle, label: job.label, definition: file, job: job, app: app, record: record))
                }
            }
        }

        // What only the system's record knows: apps set to open at login, and items of apps
        // that are kept somewhere other than the Applications folders.
        for record in index.records {
            if record.opensAtLogin {
                // An app whose own login helper is already listed is one item, not two.
                if !record.isLoginItem, index.hasLoginHelper(record) { continue }
                guard let place = index.place(of: record, resolve: resolve) else {
                    lost += 1
                    continue
                }
                // The system keeps the records of apps that were deleted. Those open nothing.
                guard FSScan.exists(place.item) else { continue }
                let label = record.bundleID ?? record.label
                add(Found(kind: .loginItem, source: .systemRecord, label: label, definition: place.item, app: place.app, record: record))
            } else if record.isAgent || record.isDaemon, !record.isLegacy {
                let kind: StartupKind = record.isDaemon ? .launchDaemon : .launchAgent
                guard let place = index.place(of: record, resolve: resolve) else {
                    lost += 1
                    continue
                }
                guard case .job(let job) = LaunchdJob.read(place.item) else { continue }
                add(Found(kind: kind, source: .appBundle, label: job.label, definition: place.item, job: job, app: place.app, record: record))
            }
        }

        var loginNote: String?
        if lost > 0 {
            let note = L("Login items: \(lost) more entries could not be understood.")
            notes.append(note)
            loginNote = note
        }

        progress(L("Checking who signed them"))
        var signatures: [String: StartupSigning] = [:]
        var items: [StartupItem] = []
        for one in found {
            if Task.isCancelled { break }
            items.append(item(from: one, launchd: launchd, index: index, signatures: &signatures, now: now))
        }

        // Two jobs of one app would both go by the app's name: tell them apart by the last
        // part of their labels. "Sauber's read" keeps the plain name.
        let plainNames = items.map(\.name)
        for login in [true, false] {
            let group = items.indices.filter { (items[$0].kind == .loginItem) == login }
            for (name, indices) in Dictionary(grouping: group, by: { items[$0].name }) where indices.count > 1 {
                for i in indices {
                    let part = items[i].label.split(separator: ".").last.map(String.init) ?? items[i].label
                    items[i].name = "\(name) (\(part))"
                }
            }
        }

        if !Task.isCancelled {
            let new = StartupMemory.note(
                zip(items, found).map { item, one in
                    // An app's own job that launchd does not know was only found because the
                    // system's record could be read, so it is news only if that is not new.
                    let onlyRecorded = one.source == .appBundle && !launchd.knows(one.label, one.kind)
                    return (item.id, onlyRecorded ? .loginItem : item.kind)
                }, unread: unread, seen: isWatched, now: now, file: StartupMemory.file(in: context.paths))
            for i in items.indices where new.contains(items[i].id) {
                items[i].isNew = true
                var facts = facts(for: items[i], found: found[i])
                facts.name = plainNames[i]
                items[i].read = StartupRead.text(facts, now: now)
            }
        }

        func order(_ a: StartupItem, _ b: StartupItem) -> Bool {
            if a.isNew != b.isNew { return a.isNew }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return StartupReport(
            loginItems: items.filter { $0.kind == .loginItem }.sorted(by: order),
            backgroundItems: items.filter { $0.kind != .loginItem }.sorted(by: order),
            loginItemsRead: records != nil,
            notes: notes,
            loginNote: loginNote,
            scannedAt: now)
    }

    // MARK: - Sources

    /// The system's record of login and background items, read by the helper. Nil when
    /// there is no helper or it could not read the record.
    private func backgroundItemRecords() async -> [BackgroundItemRecord]? {
        guard let reply = try? await context.helper.run(.dumpBackgroundItems), reply.ok,
              BackgroundItemsParser.looksLikeADump(reply.output)
        else { return nil }
        let uid = Int(system.uid)
        return BackgroundItemsParser.parse(reply.output).filter { $0.uid == nil || $0.uid == uid || $0.uid == -2 }
    }

    private var byPath: (URL, URL) -> Bool { { $0.path < $1.path } }

    private func propertyLists(in directory: URL) -> [URL] {
        FSScan.children(directory)
            .filter { $0.pathExtension == "plist" && !$0.lastPathComponent.hasPrefix(".") }
            .sorted(by: byPath)
    }

    private func apps() -> [URL] {
        Self.appFolders.flatMap { folder in
            FSScan.children(context.env.expand(folder)).filter { $0.pathExtension == "app" }.sorted(by: byPath)
        }
    }

    private func bundleIdentifier(of app: URL) -> String? {
        let info = app.appendingPathComponent("Contents/Info.plist")
        var st = stat()
        guard stat(info.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size <= LaunchdJob.largestFile,
              let data = try? Data(contentsOf: info),
              let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let id = dict["CFBundleIdentifier"] as? String, !id.isEmpty
        else { return nil }
        return id
    }

    /// What launchd itself says a job runs, for a property list this account may not open.
    /// The label is a guess from the file's name, so launchd has to name the same file.
    private func jobFromLaunchd(label: String, kind: StartupKind, file: URL) async -> LaunchdJob? {
        guard StartupManager.isPlainLabel(label) else { return nil }
        let domain = kind == .launchDaemon ? "system" : system.guiDomain
        guard let out = await system.launchctl(["print", "\(domain)/\(label)"]), out.ok else { return nil }
        let detail = LaunchctlOutput.service(out.text)
        guard let program = detail.program, let path = detail.plistPath,
              resolve(path).resolvingSymlinksInPath().path == file.resolvingSymlinksInPath().path
        else { return nil }
        return LaunchdJob(
            label: label, program: program, arguments: detail.arguments, runAtLoad: detail.runAtLoad,
            keepAlive: detail.keepAlive ? .always : .no, startInterval: detail.startInterval)
    }

    /// A path from a property list or the system's record as a place on this disk. A path
    /// below the home folder is taken as it is; any other is looked up below the root, which
    /// in tests is a folder of fixtures.
    private func resolve(_ path: String) -> URL {
        let home = context.env.home.path
        if path == home || path.hasPrefix(home + "/") { return URL(fileURLWithPath: path) }
        return context.env.expand(path)
    }

    // MARK: - From what was found to what is shown

    /// One thing that was found, before it is turned into a row.
    private struct Found {
        var kind: StartupKind
        var source: StartupSource
        var label: String
        /// The property list, or for a login item the app or helper itself.
        var definition: URL
        var job: LaunchdJob?
        /// The app the item is bundled in.
        var app: URL?
        var record: BackgroundItemRecord?
        /// The property list could not be opened by this account.
        var unreadable = false
    }

    /// The file whose signature says who is behind an item, and whether it is a script.
    private struct Subject {
        var url: URL?
        var isScript = false
        var isShell = false
        /// An interpreter that was handed a command or a module instead of a file:
        /// "sh -c …", "python -m …". There is no file of the item's own to check.
        var isCommand = false
        /// The interpreter, where there is one: "zsh", "python3".
        var interpreter: String?
    }

    private static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "fish"]
    private static let interpreters: Set<String> = shells.union([
        "python", "python2", "python3", "ruby", "perl", "node", "bun", "deno", "osascript", "php", "lua", "pwsh", "env",
    ])

    private static func isInterpreter(_ name: String) -> Bool {
        interpreters.contains(name) || name.hasPrefix("python")
    }

    /// `/bin/zsh ~/bin/backup-sync.sh` is signed by Apple, but what runs is the script. The
    /// subject of an interpreter is the file it is handed. When it is handed a command
    /// instead, the subject stays the interpreter and the item is marked as a command.
    private func subject(program: URL?, arguments: [String]) -> Subject {
        guard let program else { return Subject() }
        let name = program.lastPathComponent
        guard Self.isInterpreter(name) else { return fileSubject(program) }
        let command = Subject(url: program, isCommand: true, interpreter: name)

        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            // The command may come after several flags in one: "bash -lc '…'".
            if Self.shells.contains(name), Self.isFlag(argument, with: "c") {
                guard index < arguments.count else { return command }
                // "sh -c 'exec /path/to/tool serve'": the tool is the subject, if the
                // command starts with one.
                return firstProgram(inCommand: arguments[index]).map(fileSubject) ?? command
            }
            if ["-c", "-e", "-m"].contains(argument) { return command }
            if ["perl", "ruby"].contains(name), Self.isFlag(argument, with: "e") { return command }
            if argument.hasPrefix("-") { continue }
            if name == "env", argument.contains("="), !argument.hasPrefix("/") { continue }
            guard argument.hasPrefix("/") || argument.hasPrefix("~/") else { return command }
            let url = resolve(argument)
            if name == "env" { return fileSubject(url) }
            return Subject(url: url, isScript: true, isShell: Self.shells.contains(name), interpreter: name)
        }
        return command
    }

    /// "-lc" has the flag "c"; "--rcfile" is one long word and has none.
    private static func isFlag(_ argument: String, with letter: Character) -> Bool {
        argument.hasPrefix("-") && !argument.hasPrefix("--") && argument.dropFirst().contains(letter)
    }

    /// Folders macOS keeps sealed: nothing but the system can put a file there, so a plain
    /// script in one is Apple's although scripts carry no signature.
    private static let sealedFolders = ["/System", "/bin", "/sbin", "/usr/bin", "/usr/sbin", "/usr/lib", "/usr/libexec"]

    private func isSealed(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        guard !path.hasPrefix("/System/Volumes/Data/") else { return false }
        return Self.sealedFolders.contains { path.hasPrefix(context.env.expand($0).resolvingSymlinksInPath().path + "/") }
    }

    /// A program or a script that is run directly.
    private func fileSubject(_ url: URL) -> Subject {
        let inner = shebang(url)
        return Subject(url: url, isScript: inner != nil, isShell: inner.map { Self.shells.contains($0) } ?? false, interpreter: inner)
    }

    /// The program a shell command starts with, when it starts with the full path of a
    /// file: "exec '/usr/local/bin/tool' serve" → /usr/local/bin/tool. Anything more
    /// involved (pipes, "cd … &&", a path with spaces) gives nil.
    private func firstProgram(inCommand command: String) -> URL? {
        // More than one command: the first one does not speak for the rest.
        let plain = command.replacingOccurrences(of: "2>&1", with: "")
        guard !plain.contains(where: { ";|&`\n".contains($0) }), !plain.contains("$(") else { return nil }
        let skipped: Set<String> = ["exec", "nohup", "nice", "command"]
        for word in command.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }) {
            let token = word.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
            if skipped.contains(token) { continue }
            if token.contains("="), !token.hasPrefix("/"), !token.hasPrefix("~/") { continue }
            guard token.hasPrefix("/") || token.hasPrefix("~/") else { return nil }
            let url = resolve(token)
            var st = stat()
            guard stat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
            return url
        }
        return nil
    }

    /// The interpreter a script names in its first line ("#!/bin/zsh" → "zsh"), or nil for
    /// anything that is not a script. Reads at most the first 256 bytes of a regular file.
    private func shebang(_ url: URL) -> String? {
        var st = stat()
        guard stat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              let handle = FileHandle(forReadingAtPath: url.path)
        else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 256), head.starts(with: [0x23, 0x21]) else { return nil }
        let line = String(decoding: head.dropFirst(2), as: UTF8.self).split(whereSeparator: \.isNewline).first ?? ""
        let words = line.split(separator: " ", omittingEmptySubsequences: true)
        guard let first = words.first else { return nil }
        var name = (String(first) as NSString).lastPathComponent
        // "#!/usr/bin/env bash": the interpreter is the word after env.
        if name == "env", let next = words.dropFirst().first(where: { !$0.hasPrefix("-") && !$0.contains("=") }) {
            name = (String(next) as NSString).lastPathComponent
        }
        return name
    }

    /// The outermost app a file sits in, if it sits in one.
    private func enclosingApp(_ url: URL) -> URL? {
        var path = ""
        for part in url.pathComponents {
            path = part == "/" ? "/" : (path == "/" ? "/" + part : path + "/" + part)
            if part.hasSuffix(".app") { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    private func created(_ url: URL) -> Date? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        let seconds = Double(st.st_birthtimespec.tv_sec) + Double(st.st_birthtimespec.tv_nsec) / 1_000_000_000
        return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
    }

    private func isSaubers(_ label: String) -> Bool {
        label == AppInfo.bundleID || label == AppInfo.helperLabel || label == AppInfo.scheduleLabel
            || label.hasPrefix(AppInfo.bundleID + ".")
    }

    private func item(
        from found: Found, launchd: LaunchdSnapshot, index: RecordIndex,
        signatures: inout [String: StartupSigning], now: Date
    ) -> StartupItem {
        let env = context.env
        let home = env.home.path
        let known = found.kind == .loginItem ? nil : KnownStartupOrigin.matching(found.label)

        // What it runs.
        var program: URL?
        var programText: String?
        var arguments: [String] = []
        if found.kind == .loginItem {
            program = found.definition
            programText = env.display(found.app ?? found.definition)
        } else if let job = found.job {
            arguments = job.arguments
            if let relative = job.bundleProgram, let app = found.app {
                program = app.appendingPathComponent(relative)
            } else if let path = job.program, path.hasPrefix("/") || path.hasPrefix("~/") {
                program = resolve(path)
            }
            programText = program.map { env.display($0) } ?? job.program ?? job.bundleProgram
        }

        // Who signed it.
        let subject = found.kind == .loginItem ? Subject(url: program) : self.subject(program: program, arguments: arguments)
        var signing = StartupSigning.unknown
        if let url = subject.url {
            if let cached = signatures[url.path] {
                signing = cached
            } else {
                signing = system.signature(url)
                signatures[url.path] = signing
            }
        }
        if signing == .unsigned, let url = subject.url, isSealed(url) { signing = .apple }
        // The system's record names the developer where a certificate does not.
        let recorded = found.record?.developerName ?? index.parent(of: found.record)?.developerName
        if case .developer(let name, let team) = signing, let team, name == StartupSignature.unnamed(team: team), let recorded {
            signing = .developer(name: recorded, team: team)
        }

        // What it is called.
        let app = found.app ?? program.flatMap(enclosingApp)
        let appName = app?.deletingPathExtension().lastPathComponent
        let recordName = found.record?.name.flatMap { $0.isEmpty || $0 == found.label || $0.contains("/") ? nil : $0 }
        let name: String
        if let known {
            name = known.name(for: found.label)
        } else if found.kind == .loginItem {
            // A helper inside an app goes by the app's name: nobody knows "LaunchAtLogin".
            // The record may hang under a developer instead; that is not the item's name.
            let parent = index.parent(of: found.record).flatMap { $0.isApp ? $0.name : nil }
            name = parent ?? appName ?? recordName ?? StartupText.name(fromLabel: found.label)
        } else {
            name = recordName ?? appName ?? StartupText.name(fromLabel: found.label)
        }

        // A script inside an app is covered by the app, not signed on its own.
        let scriptApp = subject.isScript ? subject.url.flatMap(enclosingApp)?.deletingPathExtension().lastPathComponent : nil

        let vendor: String
        if let fixed = known?.vendor {
            vendor = fixed
        } else if subject.isCommand {
            if let interpreter = subject.interpreter {
                vendor = Self.shells.contains(interpreter) ? L("Shell command") : L("\(interpreter.capitalized) command")
            } else {
                vendor = L("Interpreter command")
            }
        } else {
            switch signing {
            case .developer(let developer, _): vendor = developer
            case .apple: vendor = "Apple"
            case .unsigned:
                if subject.isScript, let scriptApp {
                    vendor = L("Script in \(scriptApp)")
                } else {
                    vendor = subject.isScript ? (subject.isShell ? L("Unsigned shell script") : L("Unsigned script")) : L("Unsigned program")
                }
            case .adHoc: vendor = recorded ?? L("Signed locally")
            case .broken: vendor = L("Broken signature")
            case .missing: vendor = L("Program is missing")
            case .unknown: vendor = recorded ?? (found.unreadable ? L("Not readable") : L("Not checked"))
            }
        }

        // Whether it is on, and what launchd last saw of it.
        let state = launchd.jobs(found.kind)?[found.label]
        var isOn = !(found.job?.disabled ?? false)
        if let off = launchd.disabled(found.kind)?[found.label] { isOn = !off }
        if found.kind == .loginItem, found.record == nil {
            // Known only through launchd: it is on while launchd has it loaded.
            isOn = isOn && state != nil
        }
        if let record = found.record, !record.isOn { isOn = false }
        let isRunning = state?.isRunning ?? (found.kind == .loginItem && env.isRunning(found.label))
        let lastExit = isRunning ? nil : state?.lastExit.map { StartupExit(code: $0) }

        // How it can be changed.
        let saubers = isSaubers(found.label)
        // Apple's own: named so and running a program Apple signed. A command handed to
        // Apple's shell does not count. When there is no signature to read, it is left alone.
        let applesOwn = found.label.hasPrefix("com.apple.")
            && ((signing == .apple && !subject.isCommand) || signing == .unknown || signing == .missing)
        let control: StartupControl
        if saubers || applesOwn {
            control = .locked
        } else if found.kind == .loginItem || found.source == .appBundle || found.source == .systemRecord {
            control = .systemSettings
        } else if found.unreadable, found.job == nil, launchd.disabled(found.kind)?[found.label] == nil {
            // The label is only a guess from the file's name, and launchd does not know it.
            control = .systemSettings
        } else if found.kind == .launchDaemon {
            control = .helper
        } else if let record = found.record, !record.isOn {
            // Turned off in System Settings: only the same switch turns it back on.
            control = .systemSettings
        } else {
            control = .launchctl
        }
        let canRemove = found.kind == .launchAgent && found.source == .userAgents && control != .locked

        let when: String
        if found.kind == .loginItem {
            when = L("At login")
        } else if let job = found.job {
            when = job.when(kind: found.kind)
        } else {
            when = L("Not readable")
        }

        var item = StartupItem(
            id: StartupItem.makeID(found.kind, found.label), label: found.label, name: name, vendor: vendor,
            kind: found.kind, source: found.source, path: found.definition.path,
            displayPath: env.display(found.definition), added: created(found.definition), isOn: isOn, isNew: false,
            program: program?.path, arguments: arguments,
            runs: found.kind == .loginItem
                ? (programText ?? "")
                : StartupText.command(program: programText, arguments: arguments, home: home),
            when: when, signing: signing, isRunning: isRunning, lastExit: lastExit, control: control,
            canRemove: canRemove, appPath: app?.path, runsCommand: subject.isCommand, read: "",
            monogram: StartupText.monogram(name),
            tone: StartupText.tone(StartupItem.makeID(found.kind, found.label)))
        item.read = StartupRead.text(facts(for: item, found: found, subject: subject), now: now)
        return item
    }

    /// The facts "Sauber's read" is written from.
    private func facts(for item: StartupItem, found: Found, subject: Subject? = nil) -> StartupRead.Facts {
        let subject = subject ?? (found.kind == .loginItem
            ? Subject()
            : self.subject(program: item.program.map { URL(fileURLWithPath: $0) }, arguments: item.arguments))
        var facts = StartupRead.Facts(name: item.name, label: item.label, kind: item.kind, signing: item.signing)
        facts.isScript = subject.isScript
        facts.isCommand = subject.isCommand
        facts.interpreter = subject.interpreter
        facts.scriptApp = subject.isScript ? subject.url.flatMap(enclosingApp)?.deletingPathExtension().lastPathComponent : nil
        facts.hasTimer = found.job?.hasTimer ?? false
        facts.keptRunning = (found.job?.keepAlive ?? .no) != .no
        facts.isOn = item.isOn
        facts.isNew = item.isNew
        facts.added = item.added
        facts.control = item.control
        facts.canRemove = item.canRemove
        facts.isSaubers = isSaubers(item.label)
        facts.isUnreadable = found.unreadable && found.job == nil
        facts.known = item.kind == .loginItem ? nil : KnownStartupOrigin.matching(item.label)
        return facts
    }
}

// MARK: - What launchd says

/// One reading of launchd: which jobs it has turned off, and which it has loaded.
struct LaunchdSnapshot: Sendable {
    var guiDisabled: [String: Bool]?
    var systemDisabled: [String: Bool]?
    var guiJobs: [String: LaunchdJobState]?
    var systemJobs: [String: LaunchdJobState]?

    static func read(_ system: StartupSystem) async -> LaunchdSnapshot {
        async let guiDisabled = system.launchctl(["print-disabled", system.guiDomain])
        async let systemDisabled = system.launchctl(["print-disabled", "system"])
        async let guiJobs = system.launchctl(["print", system.guiDomain])
        async let systemJobs = system.launchctl(["print", "system"])
        func text(_ out: ProcessOutput?) -> String? { out.flatMap { $0.ok ? $0.text : nil } }
        return LaunchdSnapshot(
            guiDisabled: text(await guiDisabled).map(LaunchctlOutput.disabled),
            systemDisabled: text(await systemDisabled).map(LaunchctlOutput.disabled),
            guiJobs: text(await guiJobs).map(LaunchctlOutput.services),
            systemJobs: text(await systemJobs).map(LaunchctlOutput.services))
    }

    /// launchd told us at least which user jobs are turned off.
    var answered: Bool { guiDisabled != nil }

    func disabled(_ kind: StartupKind) -> [String: Bool]? {
        kind == .launchDaemon ? systemDisabled : guiDisabled
    }

    func jobs(_ kind: StartupKind) -> [String: LaunchdJobState]? {
        kind == .launchDaemon ? systemJobs : guiJobs
    }

    /// The job is loaded, or launchd keeps a note of it being on or off.
    func knows(_ label: String, _ kind: StartupKind) -> Bool {
        jobs(kind)?[label] != nil || disabled(kind)?[label] != nil
    }
}

// MARK: - The system's record, indexed

/// The records of `sfltool dumpbtm`, arranged for looking things up.
struct RecordIndex: Sendable {
    let records: [BackgroundItemRecord]
    private let byIdentifier: [String: BackgroundItemRecord]
    private let agents: [String: BackgroundItemRecord]
    private let daemons: [String: BackgroundItemRecord]
    private let loginItems: [String: BackgroundItemRecord]

    init(_ records: [BackgroundItemRecord]) {
        self.records = records
        var byIdentifier: [String: BackgroundItemRecord] = [:]
        var agents: [String: BackgroundItemRecord] = [:], daemons: [String: BackgroundItemRecord] = [:]
        var loginItems: [String: BackgroundItemRecord] = [:]
        for record in records {
            if byIdentifier[record.identifier] == nil { byIdentifier[record.identifier] = record }
            if record.isLoginItem {
                let key = record.bundleID ?? record.label
                if loginItems[key] == nil { loginItems[key] = record }
            } else if record.isDaemon {
                if daemons[record.label] == nil { daemons[record.label] = record }
            } else if record.isAgent {
                if agents[record.label] == nil { agents[record.label] = record }
            }
        }
        self.byIdentifier = byIdentifier
        self.agents = agents
        self.daemons = daemons
        self.loginItems = loginItems
    }

    func job(_ label: String, _ kind: StartupKind) -> BackgroundItemRecord? {
        kind == .launchDaemon ? daemons[label] : agents[label]
    }

    func loginItem(_ bundleID: String) -> BackgroundItemRecord? {
        loginItems[bundleID]
    }

    /// The app carries a helper that opens at login in its place.
    func hasLoginHelper(_ app: BackgroundItemRecord) -> Bool {
        app.embeddedIdentifiers.contains { id in
            byIdentifier[id].map { $0.isLoginItem && $0.isEnabled } ?? false
        }
    }

    /// The app or developer a record hangs under.
    func parent(of record: BackgroundItemRecord?) -> BackgroundItemRecord? {
        guard let id = record?.parentIdentifier else { return nil }
        return byIdentifier[id]
    }

    /// Where a record's item is on the disk, and the app it belongs to. A record gives
    /// either a file URL of its own or a path inside its parent app.
    func place(of record: BackgroundItemRecord, resolve: (String) -> URL) -> (item: URL, app: URL?)? {
        if let path = record.absolutePath {
            let url = resolve(path)
            return (url, url.pathExtension == "app" ? url : nil)
        }
        guard let relative = record.relativePath, !relative.split(separator: "/").contains(".."),
              let parentPath = parent(of: record)?.absolutePath
        else { return nil }
        let app = resolve(parentPath)
        return (app.appendingPathComponent(relative), app)
    }
}
