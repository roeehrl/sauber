import Foundation

/// An Android emulator (an "AVD") as its folder describes it.
struct AndroidEmulator: Sendable, Equatable {
    /// The name the emulator is started by: "Pixel_8_API_36".
    var name: String
    /// "~/.android/avd/<name>.avd"
    var folder: URL
    /// "<name>.ini" beside the folder, if it is there.
    var ini: URL?
    /// The name Android Studio shows, when the settings give one.
    var displayName: String?
    /// "36", from the system image it starts from.
    var api: String?
    /// "Pixel 8"
    var device: String?
    /// The system images it starts from, below the SDK folder: "system-images/android-36/google_apis/arm64-v8a".
    var systemImages: [String]

    /// "Pixel 8 API 36 (API 36, Pixel 8)": the name with what is known about it.
    var title: String {
        let shown = displayName ?? name
        switch (api, device) {
        case (let api?, let device?): return L("\(shown) (API \(api), \(device))")
        case (let api?, nil): return L("\(shown) (API \(api))")
        case (nil, let device?): return "\(shown) (\(device))"
        case (nil, nil): return shown
        }
    }

    /// Reads "key=value" lines, as `config.ini` has them.
    static func settings(_ text: String) -> [String: String] {
        var found: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            found[key] = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        return found
    }

    /// "system-images/android-36/google_apis/arm64-v8a/" → the same without the slash at
    /// the end, in small letters and with "/" between the parts.
    static func imagePath(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "/").split(separator: "/").joined(separator: "/").lowercased()
    }
}

/// Finds what Android emulators leave behind: the snapshot each one starts quickly from,
/// the emulators themselves, and system images no emulator starts from any more. Nothing is
/// started and `adb` is not asked: an emulator's folder says all that is needed.
struct EmulatorScanner: Sendable {
    let context: AppContext
    /// The command lines of running programs and the disks they have open, or nil when
    /// they cannot be listed.
    let running: [String]?

    static let snapshotPrefix = "emulators.snapshots:"
    static let devicePrefix = "emulators.device:"
    static let imagePrefix = "emulators.systemImage:"

    init(context: AppContext, running: [String]? = []) {
        self.context = context
        self.running = running
    }

    private var env: SystemEnvironment { context.env }

    // MARK: - Where things are

    /// A folder an environment variable names, when it is one inside the home folder of the
    /// Mac Sauber is really running on. Anything else is not followed.
    private func folder(named variables: [String], adding suffix: String = "") -> (set: Bool, url: URL?) {
        guard env.isRealRoot else { return (false, nil) }
        for variable in variables {
            guard let value = ProcessInfo.processInfo.environment[variable], !value.isEmpty else { continue }
            let url = URL(fileURLWithPath: value + suffix).standardizedFileURL
            let usable = value.hasPrefix("/") && DeveloperPaths.isInside(url, env.home) && FSScan.isFolder(url)
            return (true, usable ? url : nil)
        }
        return (false, nil)
    }

    /// Where the emulators are, and whether that is certain. It is not when a variable
    /// points somewhere Sauber does not look.
    func emulatorHome() -> (url: URL, certain: Bool) {
        let avd = folder(named: ["ANDROID_AVD_HOME"])
        if let url = avd.url { return (url, true) }
        let sdk = folder(named: ["ANDROID_SDK_HOME"], adding: "/.android/avd")
        if !avd.set, let url = sdk.url { return (url, true) }
        return (env.expand("~/.android/avd"), !avd.set && !sdk.set)
    }

    func sdk() -> URL {
        folder(named: ["ANDROID_HOME", "ANDROID_SDK_ROOT"]).url ?? env.expand("~/Library/Android/sdk")
    }

    /// The emulators in their folder, and whether every one of them could be read.
    func emulators() -> (found: [AndroidEmulator], allRead: Bool) {
        let home = emulatorHome().url
        var found: [AndroidEmulator] = []
        var allRead = true
        for folder in FSScan.children(home) where folder.pathExtension.lowercased() == "avd" && FSScan.isFolder(folder) {
            let name = folder.deletingPathExtension().lastPathComponent
            let ini = home.appendingPathComponent(name + ".ini")
            let text = try? String(contentsOf: folder.appendingPathComponent("config.ini"), encoding: .utf8)
            let settings = text.map(AndroidEmulator.settings) ?? [:]
            let images = settings.filter { $0.key.hasPrefix("image.sysdir.") }.values.map(AndroidEmulator.imagePath).filter { !$0.isEmpty }.sorted()
            if images.isEmpty { allRead = false }
            // "system-images/android-36/…": the part after "android-" is the API level.
            let api = images.first.flatMap { $0.split(separator: "/").dropFirst().first }
                .map { $0.hasPrefix("android-") ? String($0.dropFirst("android-".count)) : String($0) }
            let device = settings["hw.device.name"].flatMap { $0.isEmpty ? nil : Self.deviceName($0) }
            found.append(AndroidEmulator(
                name: name, folder: folder, ini: FSScan.exists(ini) ? ini : nil,
                displayName: settings["avd.ini.displayname"].flatMap { $0.isEmpty ? nil : $0 },
                api: api, device: device, systemImages: images))
        }
        return (found.sorted { $0.name < $1.name }, allRead)
    }

    /// "pixel_8" → "Pixel 8"
    static func deviceName(_ raw: String) -> String {
        raw.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    // MARK: - Running

    /// Whether an emulator is running: a `qemu-system-…` or `emulator` command was started
    /// with its name, or a program has one of its disks open. The ".lock" files in its
    /// folder say nothing: they stay behind when an emulator ends.
    static func isRunning(_ emulator: AndroidEmulator, lines: [String], commands: CommandText) -> Bool {
        if commands.names(emulator.folder) || commands.names(emulator.folder.resolvingSymlinksInPath()) { return true }
        for line in lines {
            let words = line.split(separator: " ").map(String.init)
            guard let program = words.first.map(FSScan.lastName) else { continue }
            guard program.hasPrefix("qemu-system-") || program.hasPrefix("emulator") || line.contains("/qemu-system-") else { continue }
            if words.contains("@" + emulator.name) { return true }
            if let flag = words.firstIndex(of: "-avd"), flag + 1 < words.count, words[flag + 1] == emulator.name { return true }
        }
        return false
    }

    // MARK: - Scan

    func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DeveloperGroup {
        let settings = context.settings.value
        let days = settings.staleSimulatorDays
        let cutoff = env.now().addingTimeInterval(-Double(days) * 86_400)
        let exclusions = DeveloperExclusions(env: env, settings: settings)
        let safety = PathSafety(env: env)
        let home = emulatorHome()
        guard !exclusions.covers(home.url) else { return DeveloperGroup(id: .emulators, rows: []) }
        if FSScan.isFolder(home.url) { progress(env.display(home.url)) }
        let (emulators, allRead) = emulators()

        var rows: [DeveloperRow] = []
        var notes: [String] = []
        if let running {
            let commands = CommandText(running)
            var snapshots: [DeveloperPart] = []
            var devices: [DeveloperPart] = []
            var runningCount = 0
            for emulator in emulators where !exclusions.touches(emulator.folder) {
                if Self.isRunning(emulator, lines: running, commands: commands) {
                    runningCount += 1
                    continue
                }
                let quick = quickBootPart(emulator, safety: safety)
                if let quick { snapshots.append(quick) }
                if let device = devicePart(emulator, without: quick?.bytes ?? 0, cutoff: cutoff, safety: safety) { devices.append(device) }
            }
            if !snapshots.isEmpty {
                snapshots.sort { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
                rows.append(DeveloperRow(
                    id: "emulators.snapshots", title: L("Quick-boot snapshots and caches"),
                    detail: L("For \(snapshots.count) emulators"), evidence: env.display(home.url) + "/<name>.avd/snapshots/default_boot",
                    layout: .twoLine, parts: snapshots,
                    why: L("The picture of itself an emulator saves when it closes, so that it starts in seconds, and its cache partition. Snapshots you saved and named yourself are not touched."),
                    whatHappens: L("The next start of each emulator is a full boot, and the snapshot is saved again when it closes. Emulators that are running are left out, and the cache of one with snapshots of your own stays.")))
            }
            if !devices.isEmpty {
                devices.sort { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
                let stale = devices.filter(\.stale).count
                rows.append(DeveloperRow(
                    id: "emulators.devices", title: L("Emulators"),
                    detail: L("\(String(stale)) of \(devices.count) emulators not used in \(String(days)) days"),
                    evidence: env.display(home.url), layout: .twoLine, parts: devices, holdsData: true, showsTotal: true,
                    why: L("Each emulator has its own storage, with the apps and data that were put on it. Android Studio makes a new, empty one in a minute, but not what was on it, so Sauber never selects one for you."),
                    whatHappens: L("The emulator and its settings file are moved to the Trash, where they stay until you empty it. Its system image stays. Emulators that are running are left out.")))
            }
            if runningCount > 0 { notes.append(L("\(runningCount) running emulators are not listed.")) }
        } else if !emulators.isEmpty {
            notes.append(L("The running programs could not be listed, so no emulator is offered."))
        }

        // Without every emulator's settings nobody knows which images are in use.
        if home.certain, allRead, let images = imageRow(emulators, cutoff: cutoff, days: days, exclusions: exclusions, safety: safety) {
            rows.append(images)
        }
        return DeveloperGroup(id: .emulators, rows: rows, note: notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    /// The snapshots a user saved and named, as opposed to the one the emulator saves itself.
    static func namedSnapshots(_ emulator: AndroidEmulator) -> [URL] {
        FSScan.children(emulator.folder.appendingPathComponent("snapshots")).filter {
            FSScan.isFolder($0) && $0.lastPathComponent != "default_boot"
        }
    }

    /// What an emulator rebuilds by itself: the quick-boot snapshot, and its cache partition
    /// unless a snapshot of the user's own was taken with that cache in it.
    private func quickBootPart(_ emulator: AndroidEmulator, safety: PathSafety) -> DeveloperPart? {
        var names = ["snapshots/default_boot"]
        if Self.namedSnapshots(emulator).isEmpty { names += ["cache.img", "cache.img.qcow2"] }
        let paths = names.map { emulator.folder.appendingPathComponent($0) }.filter {
            FSScan.exists($0) && !FSScan.isSymlink($0) && safety.isSafe($0, method: .delete, machineFiles: true)
        }
        let measure = paths.reduce(FSMeasure.zero) { var m = $0; m.add(FSScan.measure($1)); return m }
        guard measure.bytes > 0 else { return nil }
        return DeveloperPart(
            id: Self.snapshotPrefix + emulator.name, title: L("Quick-boot snapshot of \(emulator.displayName ?? emulator.name)"),
            paths: paths, method: .delete, bytes: measure.bytes, items: max(measure.files, 1), modified: measure.newest,
            removesMachineFiles: true)
    }

    /// The emulator itself. Its size leaves out what the snapshots row already counts.
    private func devicePart(_ emulator: AndroidEmulator, without counted: Int64, cutoff: Date, safety: PathSafety) -> DeveloperPart? {
        let paths = [emulator.folder] + [emulator.ini].compactMap { $0 }
        guard paths.allSatisfy({ safety.isSafe($0, method: .trash) }) else { return nil }
        let measure = paths.reduce(FSMeasure.zero) { var m = $0; m.add(FSScan.measure($1)); return m }
        let bytes = max(measure.bytes - counted, 0)
        guard bytes > 0 else { return nil }
        let used = Self.lastUsed(emulator) ?? measure.newest
        return DeveloperPart(
            id: Self.devicePrefix + emulator.name, title: emulator.title, paths: paths, method: .trash, bytes: bytes,
            items: 1, stale: used.map { $0 < cutoff } ?? false, modified: used)
    }

    /// When an emulator last ran: the newest of the files it writes at the top of its folder.
    static func lastUsed(_ emulator: AndroidEmulator) -> Date? {
        FSScan.children(emulator.folder).compactMap { file -> Date? in
            guard !FSScan.isFolder(file) else { return nil }
            return (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }.max()
    }

    /// System images under the SDK that no emulator starts from.
    private func imageRow(
        _ emulators: [AndroidEmulator], cutoff: Date, days: Int, exclusions: DeveloperExclusions, safety: PathSafety
    ) -> DeveloperRow? {
        let images = sdk().appendingPathComponent("system-images")
        guard FSScan.isFolder(images), !FSScan.isSymlink(images), !exclusions.covers(images) else { return nil }
        let used = Set(emulators.flatMap(\.systemImages))
        var parts: [DeveloperPart] = []
        func folders(_ url: URL) -> [URL] { FSScan.children(url).filter { FSScan.isFolder($0) } }
        for api in folders(images) {
            for tag in folders(api) {
                for abi in folders(tag) {
                    let name = [api, tag, abi].map(\.lastPathComponent).joined(separator: "/")
                    guard !used.contains(AndroidEmulator.imagePath("system-images/" + name)),
                          !exclusions.touches(abi), safety.isSafe(abi, method: .delete)
                    else { continue }
                    let measure = FSScan.measure(abi)
                    guard measure.bytes > 0 else { continue }
                    parts.append(DeveloperPart(
                        id: Self.imagePrefix + name, title: L("System image \(name)"), paths: [abi], method: .delete,
                        bytes: measure.bytes, items: max(measure.files, 1),
                        stale: measure.newest.map { $0 < cutoff } ?? false, modified: measure.newest))
                }
            }
        }
        guard !parts.isEmpty else { return nil }
        parts.sort { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
        let stale = parts.filter(\.stale).count
        return DeveloperRow(
            id: "emulators.systemImages", title: L("System images no emulator uses"),
            detail: L("\(String(stale)) of \(parts.count) images not touched in \(String(days)) days"),
            evidence: env.display(images), layout: .twoLine, parts: parts, showsTotal: true,
            why: L("Android systems that emulators start from. No emulator on this Mac uses these, and Android Studio downloads one again when you make an emulator for it."),
            whatHappens: L("Images that nobody touched for \(days) days are deleted. No emulator is changed."))
    }

    // MARK: - Right before a clean

    /// Why a part of an emulator must be left alone after all, or nil when it may go.
    func problem(with part: DeveloperPart) -> String? {
        let prefix = [Self.snapshotPrefix, Self.devicePrefix].first { part.id.hasPrefix($0) }
        guard let prefix else { return nil }
        guard let running else { return L("Sauber could not check which programs are running") }
        let name = String(part.id.dropFirst(prefix.count))
        guard let emulator = emulators().found.first(where: { $0.name == name }) else { return L("it is no longer there") }
        if Self.isRunning(emulator, lines: running, commands: CommandText(running)) { return L("it is running") }
        // A snapshot taken since the scan may hold the cache that was about to go.
        if prefix == Self.snapshotPrefix, !Self.namedSnapshots(emulator).isEmpty,
           part.paths.contains(where: { $0.lastPathComponent.hasPrefix("cache.img") }) {
            return L("a snapshot of your own was saved since the scan")
        }
        if prefix == Self.devicePrefix, part.stale, let known = part.modified, let used = Self.lastUsed(emulator),
           used > known.addingTimeInterval(1) {
            return L("it was used since the scan")
        }
        return nil
    }
}

extension ContainerScanner {
    static let orphanDiskPrefix = "containers.orphanDisk."

    /// Data disks of Colima profiles that are gone: `colima delete` keeps a profile's disk
    /// unless it is told otherwise. A disk counts as left behind when Colima lists no
    /// profile for it, no machine folder is beside it, nothing has it attached and no
    /// running program names it.
    func orphanDisks(profiles: [ColimaProfile], running: [String]) -> [URL] {
        guard let home = colimaHome() else { return [] }
        let lima = home.appendingPathComponent("_lima")
        let instances = Set(profiles.map(\.instance))
        let commands = CommandText(running)
        return FSScan.children(lima.appendingPathComponent("_disks")).filter { disk in
            let name = disk.lastPathComponent
            guard FSScan.isFolder(disk), name == "colima" || name.hasPrefix("colima-") else { return false }
            guard !instances.contains(name), !FSScan.exists(lima.appendingPathComponent(name)) else { return false }
            // Lima links a disk to the machine that has it attached.
            guard !FSScan.exists(disk.appendingPathComponent("in_use_by")) else { return false }
            guard !commands.names(disk), !commands.names(disk.resolvingSymlinksInPath()) else { return false }
            return !running.contains { line in
                line.contains("limactl") && line.split(separator: " ").last.map(String.init) == name
            }
        }.sorted { $0.path < $1.path }
    }

    func orphanDiskRow(running: [String]?, progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DeveloperRow? {
        let env = context.env
        let exclusions = DeveloperExclusions(env: env, settings: context.settings.value)
        guard let running, tools.has("colima"), let home = colimaHome(), !exclusions.covers(home) else { return nil }
        let disks = home.appendingPathComponent("_lima/_disks")
        guard FSScan.isFolder(disks), let profiles = await colimaProfiles() else { return nil }
        let days = context.settings.value.staleSimulatorDays
        let cutoff = env.now().addingTimeInterval(-Double(days) * 86_400)
        let safety = PathSafety(env: env)
        var parts: [DeveloperPart] = []
        for disk in orphanDisks(profiles: profiles, running: running) {
            guard !exclusions.touches(disk), safety.isSafe(disk, method: .trash) else { continue }
            let measure = FSScan.measure(disk)
            guard measure.bytes > 0 else { continue }
            let name = disk.lastPathComponent
            parts.append(DeveloperPart(
                id: Self.orphanDiskPrefix + name, title: L("Colima disk \(name)"), paths: [disk], method: .trash,
                bytes: measure.bytes, items: 1, stale: measure.newest.map { $0 < cutoff } ?? false, modified: measure.newest))
        }
        guard !parts.isEmpty else { return nil }
        parts.sort { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
        return DeveloperRow(
            id: "containers.orphanDisks", title: L("Colima disks without a profile"),
            detail: L("\(parts.count) data disks whose profile is gone"), evidence: env.display(disks), layout: .twoLine,
            parts: parts, holdsData: true,
            why: L("Deleting a Colima profile can leave its data disk behind, with every image and volume that was in it. No profile uses these now; a new profile of the same name would pick its disk up again."),
            whatHappens: L("Each disk is moved to the Trash, where it stays until you empty it."))
    }

    /// Why a disk must stay after all: a profile for it may have been made since the scan.
    func orphanDiskProblem(_ part: DeveloperPart, profiles: [ColimaProfile]?, running: [String]?) -> String? {
        guard let running else { return L("Sauber could not check which programs are running") }
        guard let profiles else { return L("the Colima profiles could not be listed again") }
        guard let disk = part.paths.first, FSScan.exists(disk) else { return L("it is no longer there") }
        let left = orphanDisks(profiles: profiles, running: running).map { VirtualMachineScanner.key($0) }
        return left.contains(VirtualMachineScanner.key(disk)) ? nil : L("a profile uses it again")
    }
}
