import Foundation

/// A virtual machine found on this Mac: a whole computer in a folder, a bundle or one file.
struct VirtualMachine: Sendable, Equatable {
    /// The tool or app it belongs to. Each kind is a row of its own.
    enum Kind: String, Sendable, CaseIterable {
        case lume, lima, tart, utm, parallels, vmware, virtualBox, virtualBuddy, other, diskImage

        var rowTitle: String {
            switch self {
            case .lume: L("Lume virtual machines")
            case .lima: L("Lima machines")
            case .tart: L("Tart virtual machines")
            case .utm: L("UTM virtual machines")
            case .parallels: L("Parallels virtual machines")
            case .vmware: L("VMware virtual machines")
            case .virtualBox: L("VirtualBox virtual machines")
            case .virtualBuddy: L("VirtualBuddy virtual machines")
            case .other: L("Other virtual machines")
            case .diskImage: L("Disk images of virtual machines")
            }
        }

        /// The command-line tool that lists its machines and deletes one, if it has one.
        var tool: String? {
            switch self {
            case .lume: "lume"
            case .lima: "limactl"
            case .tart: "tart"
            default: nil
            }
        }

        var toolName: String {
            switch self {
            case .lume: "Lume"
            case .lima: "Lima"
            case .tart: "Tart"
            default: ""
            }
        }

        /// The app that must be closed before a machine of this kind is moved.
        var ownerApps: [String] {
            switch self {
            case .utm: ["com.utmapp.UTM"]
            case .parallels: ["com.parallels.desktop.console"]
            case .vmware: ["com.vmware.fusion"]
            case .virtualBox: ["org.virtualbox.app.VirtualBox"]
            case .virtualBuddy: ["codes.rambo.VirtualBuddy"]
            default: []
            }
        }

        /// The kind a bundle with this extension is.
        static func bundle(_ ext: String) -> Kind? {
            switch ext {
            case "utm": .utm
            case "pvm": .parallels
            case "vmwarevm": .vmware
            case "vbvm": .virtualBuddy
            default: nil
            }
        }
    }

    var kind: Kind
    var name: String
    /// The folder, bundle or disk file that is the machine.
    var location: URL
    /// What its tool said: running or not. Nil when no tool lists it.
    var toolSaysRunning: Bool?
    /// Lume's name for the place the machine is stored in.
    var storage: String?
    /// The space the tool says it takes, for a disk Sauber cannot measure itself.
    var toolBytes: Int64?

    /// The command that deletes it, for the kinds that have a tool. Nil when its name could
    /// be taken for an option or a path.
    var removal: [String]? {
        guard CleanEngine.isPlainName(name) else { return nil }
        switch kind {
        case .lume:
            guard let storage, CleanEngine.isPlainName(storage) else { return nil }
            return ["delete", name, "--storage", storage, "--force"]
        case .lima, .tart:
            return ["delete", name]
        default:
            return nil
        }
    }
}

/// What the tools that keep virtual machines say they have. Nil where a tool is not
/// installed or did not answer.
struct MachineListings: Sendable {
    var lume: [VirtualMachine]?
    var lima: [VirtualMachine]?
    var tart: [VirtualMachine]?

    func machines(_ kind: VirtualMachine.Kind) -> [VirtualMachine]? {
        switch kind {
        case .lume: lume
        case .lima: lima
        case .tart: tart
        default: nil
        }
    }
}

/// Finds virtual machines three ways and merges what it finds: the tools that keep machines
/// are asked for their lists, the home folder is searched for machines by what they look
/// like on disk, and the folders of those tools are searched for the installer images
/// machines are made from. Nothing is started, stopped or opened to look inside.
struct VirtualMachineScanner: Sendable {
    let context: AppContext
    let tools: DeveloperTools
    /// The command lines of running programs and the disks they have open, or nil when
    /// they cannot be listed.
    let running: [String]?

    static let partPrefix = "vm."
    static let installerPrefix = "vm.installer:"
    /// A loose disk file counts as a machine's from this size on. Tests lower it.
    var diskImageBytes: Int64 = 1_000_000_000
    /// An .iso smaller than this is rarely a system to install.
    var installerBytes: Int64 = 500_000_000
    static let diskExtensions: Set<String> = ["qcow2", "vdi", "vmdk"]

    init(context: AppContext, running: [String]? = []) {
        self.context = context
        self.tools = DeveloperTools(env: context.env)
        self.running = running
    }

    private var env: SystemEnvironment { context.env }

    private var exclusions: DeveloperExclusions {
        DeveloperExclusions(env: env, settings: context.settings.value)
    }

    // MARK: - Scan

    func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DeveloperGroup {
        let days = context.settings.value.staleSimulatorDays
        let cutoff = env.now().addingTimeInterval(-Double(days) * 86_400)
        let exclusions = exclusions
        let safety = PathSafety(env: env)

        let listings = await listings()
        let disk = onDisk(progress: progress)

        // One machine found twice is one machine. What a tool says about it comes first.
        var machines: [VirtualMachine] = []
        var seen = Set<String>()
        for machine in (listings.lume ?? []) + (listings.lima ?? []) + (listings.tart ?? []) + disk.machines {
            guard seen.insert(Self.key(machine.location)).inserted else { continue }
            machines.append(machine)
        }

        // A tool that is installed and did not answer cannot say which of its machines is
        // running, so what lies in its folders is not offered.
        var silent: [VirtualMachine.Kind] = []
        for kind in [VirtualMachine.Kind.lume, .lima, .tart] where tools.has(kind.tool ?? "") && listings.machines(kind) == nil {
            let places = toolPlaces(kind)
            machines.removeAll { m in places.contains { DeveloperPaths.isInside(m.location, $0) } }
            silent.append(kind)
        }

        var notes: [String] = silent.map { L("\($0.toolName) did not list its machines, so none of them is offered.") }
        var rows: [DeveloperRow] = []
        var runningCount = 0
        if let running {
            let commands = CommandText(running)
            var parts: [(machine: VirtualMachine, part: DeveloperPart)] = []
            for machine in machines {
                guard !exclusions.touches(machine.location) else { continue }
                if isRunning(machine, lines: running, commands: commands) {
                    runningCount += 1
                    continue
                }
                guard let part = part(for: machine, cutoff: cutoff, safety: safety) else { continue }
                parts.append((machine, part))
            }
            // A row for each kind, and within a kind for each disk: what is on an external
            // drive frees no space on the Mac and says so.
            for kind in VirtualMachine.Kind.allCases {
                let ofKind = parts.filter { $0.machine.kind == kind }
                for volume in Set(ofKind.map(\.part.volume)).sorted(by: { ($0 ?? "") < ($1 ?? "") }) {
                    let chosen = ofKind.filter { $0.part.volume == volume }.map(\.part).sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
                    rows.append(row(kind, chosen, volume: volume, days: days))
                }
            }
            if runningCount > 0 { notes.insert(L("\(runningCount) running machines are not listed."), at: 0) }
        } else if !machines.isEmpty {
            notes.insert(L("The running programs could not be listed, so no virtual machine is offered."), at: 0)
        }

        if let installers = installerRow(disk.installers, cutoff: cutoff, days: days, safety: safety) { rows.append(installers) }
        return DeveloperGroup(id: .virtualMachines, rows: rows, note: notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    /// Paths are compared with links followed and without case, as Mac disks do by default.
    static func key(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
    }

    // MARK: - Asking the tools

    func listings(only kinds: Set<VirtualMachine.Kind> = [.lume, .lima, .tart]) async -> MachineListings {
        async let lume = kinds.contains(.lume) ? lumeMachines() : nil
        async let lima = kinds.contains(.lima) ? limaMachines() : nil
        async let tart = kinds.contains(.tart) ? tartMachines() : nil
        return await MachineListings(lume: lume, lima: lima, tart: tart)
    }

    /// The places Lume stores machines in, by the names it gives them: the `vmLocations` of
    /// `~/.config/lume/config.yaml`.
    func lumeLocations() -> [String: URL] {
        guard let text = try? String(contentsOf: env.expand("~/.config/lume/config.yaml"), encoding: .utf8) else { return [:] }
        return Self.lumeLocations(in: text).reduce(into: [:]) { found, entry in
            if entry.path == "~" || entry.path.hasPrefix("~/") || entry.path.hasPrefix("/") {
                found[entry.name] = env.expand(entry.path).standardizedFileURL
            }
        }
    }

    /// Reads the `- name: "x"` / `path: "…"` pairs under `vmLocations:`.
    static func lumeLocations(in yaml: String) -> [(name: String, path: String)] {
        var found: [(name: String, path: String)] = []
        var inside = false
        var name: String?
        func value(_ line: Substring, after key: String) -> String? {
            guard line.hasPrefix(key) else { return nil }
            let raw = line.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
            return raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        for raw in yaml.split(whereSeparator: \.isNewline) {
            if !inside {
                inside = raw.trimmingCharacters(in: .whitespaces) == "vmLocations:"
                continue
            }
            // The list ends where a line starts at the left edge again.
            guard raw.first == " " || raw.first == "\t" || raw.first == "-" else { break }
            var line = Substring(raw.trimmingCharacters(in: .whitespaces))
            if line.hasPrefix("#") || line.isEmpty { continue }
            if line.hasPrefix("-") {
                name = nil
                line = Substring(line.dropFirst().trimmingCharacters(in: .whitespaces))
            }
            if let n = value(line, after: "name:") {
                name = n
            } else if let p = value(line, after: "path:"), let n = name, !n.isEmpty, !p.isEmpty {
                found.append((n, p))
                name = nil
            }
        }
        return found
    }

    /// `lume ls --format json`: an array with a name, a status and a storage place for each.
    func lumeMachines() async -> [VirtualMachine]? {
        guard let output = await tools.run("lume", ["ls", "--format", "json"], timeout: 15) else { return nil }
        guard let entries = Self.parseLume(output.text) else { return nil }
        let locations = lumeLocations()
        return entries.compactMap { entry in
            guard let place = entry.location.flatMap({ locations[$0] }) else { return nil }
            return VirtualMachine(
                kind: .lume, name: entry.name, location: place.appendingPathComponent(entry.name),
                toolSaysRunning: entry.status.lowercased() != "stopped", storage: entry.location, toolBytes: entry.allocated)
        }
    }

    static func parseLume(_ text: String) -> [(name: String, status: String, location: String?, allocated: Int64?)]? {
        // A banner may come before the list.
        guard let start = text.firstIndex(of: "["),
              let list = try? JSONSerialization.jsonObject(with: Data(text[start...].utf8)) as? [[String: Any]]
        else { return nil }
        return list.compactMap { entry in
            // Without a status nobody knows whether it runs: it counts as running.
            guard let name = entry["name"] as? String else { return nil }
            let size = (entry["diskSize"] as? [String: Any])?["allocated"] as? NSNumber
            return (name, entry["status"] as? String ?? "", entry["locationName"] as? String, size?.int64Value)
        }
    }

    /// `limactl list --json`: one JSON object per line. Colima's machines are Lima's too,
    /// in a folder of Colima's own, and belong to the Containers rows.
    func limaMachines() async -> [VirtualMachine]? {
        guard let output = await tools.run("limactl", ["list", "--json"], timeout: 15) else { return nil }
        let colima = ["~/.colima", "~/.config/colima"].map(env.expand)
        return Self.parseLima(output.text).compactMap { entry in
            let folder = URL(fileURLWithPath: entry.dir).standardizedFileURL
            guard entry.dir.hasPrefix("/"), !colima.contains(where: { DeveloperPaths.isInside(folder, $0) }) else { return nil }
            return VirtualMachine(
                kind: .lima, name: entry.name, location: folder, toolSaysRunning: entry.status.lowercased() != "stopped")
        }
    }

    static func parseLima(_ text: String) -> [(name: String, status: String, dir: String)] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let name = object["name"] as? String, let dir = object["dir"] as? String
            else { return nil }
            return (name, object["status"] as? String ?? "", dir)
        }
    }

    /// `tart list --format json`. Only the machines made here: what Tart pulled from a
    /// registry is a cache of its own.
    func tartMachines() async -> [VirtualMachine]? {
        guard let output = await tools.run("tart", ["list", "--format", "json"], timeout: 15) else { return nil }
        guard let entries = Self.parseTart(output.text) else { return nil }
        let folder = env.expand("~/.tart/vms")
        return entries.map { entry in
            VirtualMachine(
                kind: .tart, name: entry.name, location: folder.appendingPathComponent(entry.name),
                toolSaysRunning: entry.state.lowercased() != "stopped")
        }
    }

    static func parseTart(_ text: String) -> [(name: String, state: String)]? {
        guard let start = text.firstIndex(of: "["),
              let list = try? JSONSerialization.jsonObject(with: Data(text[start...].utf8)) as? [[String: Any]]
        else { return nil }
        return list.compactMap { entry in
            guard let name = entry["Name"] as? String ?? entry["name"] as? String else { return nil }
            let source = (entry["Source"] as? String ?? entry["source"] as? String ?? "local").lowercased()
            guard source == "local" else { return nil }
            return (name, entry["State"] as? String ?? entry["state"] as? String ?? "")
        }
    }

    /// The folders a tool keeps its machines in.
    func toolPlaces(_ kind: VirtualMachine.Kind) -> [URL] {
        switch kind {
        case .lume: [env.expand("~/.lume")] + Array(lumeLocations().values)
        case .lima: [env.expand("~/.lima")]
        case .tart: [env.expand("~/.tart")]
        default: []
        }
    }

    // MARK: - Looking on the disk

    struct OnDisk: Sendable {
        var machines: [VirtualMachine] = []
        var installers: [URL] = []
    }

    /// Folders that hold machines and that the search of the home folder does not enter,
    /// because they are hidden or in the Library.
    private var machinePlaces: [URL] {
        let known = [
            "~/.lume", "~/.tart/vms", "~/Library/Containers/com.utmapp.UTM/Data/Documents",
            "~/Library/Application Support/VirtualBuddy", "~/Parallels", "~/Virtual Machines.localized",
            "~/Virtual Machines", "~/VirtualBox VMs",
        ].map(env.expand)
        return known + lumeLocations().values.filter { DeveloperPaths.isInside($0, env.home) }
    }

    /// Folders of tools that keep installer images: their caches and download folders.
    private var installerPlaces: [URL] {
        [
            "~/.tart/cache", "~/.lume/cache", "~/Library/Application Support/VirtualBuddy",
            "~/Library/Containers/com.utmapp.UTM/Data", "~/Library/Caches/com.utmapp.UTM",
            "~/Library/Application Support/com.utmapp.UTM", "~/Library/Caches/lima",
        ].map(env.expand)
    }

    /// Machines by what they look like: a bundle of an app that runs machines, a folder with
    /// a VirtualBox description in it, a folder with a disk and the memory of its firmware
    /// (the layout Apple's framework uses), or a large disk file on its own.
    func onDisk(progress: @escaping @Sendable (String) -> Void = { _ in }) -> OnDisk {
        var found = OnDisk()
        var seen = Set<String>()
        let exclusions = exclusions
        let home = env.home.standardizedFileURL.path
        // What a tool downloaded is not a machine somebody made.
        let caches = Set(["~/.lume/cache", "~/.tart/cache"].map { env.expand($0).standardizedFileURL.path })

        func visit(_ folder: URL, level: Int, limit: Int, installersOnly: Bool) {
            guard !Task.isCancelled, seen.insert(folder.path + (installersOnly ? "#" : "")).inserted, !exclusions.covers(folder) else { return }
            let children = FSScan.children(folder)
            let names = Set(children.map { $0.lastPathComponent.lowercased() })
            let isMachine = names.contains("disk.img") && names.contains("nvram.bin")
            let isVirtualBox = children.contains { $0.pathExtension.lowercased() == "vbox" }
            if isMachine || isVirtualBox {
                // Nothing inside a machine is looked at.
                if !installersOnly, folder.path != home {
                    found.machines.append(VirtualMachine(
                        kind: isMachine ? .other : .virtualBox, name: folder.lastPathComponent, location: folder))
                }
                return
            }
            let isHome = folder.path == home
            if level <= 1 { progress(env.display(folder)) }
            for child in children {
                let name = child.lastPathComponent
                let ext = child.pathExtension.lowercased()
                // Listing a folder already says which entries are folders; a link to one is
                // not among them. Nothing more is asked about the many files that are neither
                // a disk nor an installer: a home folder has hundreds of thousands.
                if child.hasDirectoryPath {
                    if let kind = VirtualMachine.Kind.bundle(ext) {
                        if !installersOnly, !exclusions.covers(child) {
                            found.machines.append(VirtualMachine(
                                kind: kind, name: child.deletingPathExtension().lastPathComponent, location: child))
                        }
                        continue
                    }
                    // An Android emulator has disks of its own kind; its rows are elsewhere.
                    if ext == "avd" || BuildFolderFinder.bundleExtensions.contains(ext) { continue }
                    if !installersOnly {
                        if caches.contains(child.standardizedFileURL.path) { continue }
                        if name.hasPrefix(".") || BuildFolderFinder.skippedNames.contains(name) { continue }
                        if isHome, BuildFolderFinder.homeSkips.contains(name) { continue }
                    }
                    if level < limit { visit(child, level: level + 1, limit: limit, installersOnly: installersOnly) }
                } else if installersOnly {
                    if isInstaller(child) { found.installers.append(child) }
                } else if Self.diskExtensions.contains(ext),
                          Self.allocatedBytes(child) >= diskImageBytes, !exclusions.covers(child) {
                    found.machines.append(VirtualMachine(kind: .diskImage, name: name, location: child))
                }
            }
        }

        for root in BuildFolderScanner(context: context, running: running).roots() {
            visit(root.standardizedFileURL, level: 0, limit: WorktreeScanner.depth, installersOnly: false)
        }
        for place in machinePlaces where FSScan.isFolder(place) && !FSScan.isSymlink(place) {
            visit(place.standardizedFileURL, level: 0, limit: 3, installersOnly: false)
        }
        for place in installerPlaces where FSScan.isFolder(place) && !FSScan.isSymlink(place) {
            visit(place.standardizedFileURL, level: 0, limit: 5, installersOnly: true)
        }
        return found
    }

    /// An image a machine is installed from: any .ipsw, and an .iso big enough to be a system.
    func isInstaller(_ file: URL) -> Bool {
        switch file.pathExtension.lowercased() {
        case "ipsw": Self.allocatedBytes(file) > 0
        case "iso": Self.allocatedBytes(file) >= installerBytes
        default: false
        }
    }

    /// The space a file takes on disk. Disk images are sparse: their length says little.
    static func allocatedBytes(_ file: URL) -> Int64 {
        var st = stat()
        guard lstat(file.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return 0 }
        return Int64(st.st_blocks) * 512
    }

    // MARK: - Running

    /// Whether a machine is running, as far as anything on this Mac shows: its tool says
    /// so, a running program names it or has its disk open, or its app left a lock in it.
    func isRunning(_ machine: VirtualMachine, lines: [String], commands: CommandText) -> Bool {
        if machine.toolSaysRunning == true { return true }
        if commands.names(machine.location) || commands.names(machine.location.resolvingSymlinksInPath()) { return true }
        for line in lines {
            let words = line.split(separator: " ").map(String.init)
            guard let program = words.first.map(FSScan.lastName) else { continue }
            switch machine.kind {
            case .lume, .tart, .other:
                // "lume run <name>", "tart run <name>". A folder of the same layout that no
                // tool listed may be either one's.
                if ["lume", "tart"].contains(program), words.contains("run"), words.contains(machine.name) { return true }
            case .lima:
                // "limactl hostagent --pidfile … <name>"
                if program == "limactl", words.contains("hostagent"), words.last == machine.name { return true }
            case .parallels:
                // Parallels runs a machine in a program of its own that does not name it.
                if program == "prl_vm_app" || line.contains("/prl_vm_app") { return true }
            case .virtualBox:
                if ["VBoxHeadless", "VirtualBoxVM"].contains(program) || line.contains("/VirtualBoxVM") || line.contains("/VBoxHeadless") {
                    return true
                }
            default:
                break
            }
        }
        if machine.kind == .vmware, Self.hasLock(machine.location) { return true }
        return false
    }

    /// VMware keeps a ".lck" folder beside each file of a machine that is open.
    static func hasLock(_ bundle: URL) -> Bool {
        FSScan.children(bundle).contains { $0.pathExtension.lowercased() == "lck" }
    }

    // MARK: - Parts and rows

    /// The name of the disk `url` is on when that is not the disk the home folder is on.
    func otherVolume(_ url: URL) -> String? {
        guard let there = env.volume(of: url), let here = env.volume(of: env.home), there != here else { return nil }
        let volumes = env.expand("/Volumes").standardizedFileURL.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        if parts.count > volumes.count, Array(parts.prefix(volumes.count)) == volumes { return parts[volumes.count] }
        if let name = (try? url.resourceValues(forKeys: [.volumeNameKey]))?.volumeName, !name.isEmpty { return name }
        return L("another disk")
    }

    /// When something in a machine last changed: its disk, the memory of its firmware and
    /// its settings, or for a bundle the newest file in it.
    static func lastChanged(_ location: URL, measure: FSMeasure) -> Date? {
        let files = ["disk.img", "nvram.bin", "config.json"].map { location.appendingPathComponent($0) }
        let dates = files.compactMap { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
        return dates.max() ?? measure.newest
    }

    static func partID(_ machine: VirtualMachine) -> String {
        partPrefix + machine.kind.rawValue + ":" + machine.location.standardizedFileURL.path
    }

    /// The kind a part was made for, from its ID.
    static func kind(of part: DeveloperPart) -> VirtualMachine.Kind? {
        guard part.id.hasPrefix(partPrefix), !part.id.hasPrefix(installerPrefix) else { return nil }
        let rest = part.id.dropFirst(partPrefix.count)
        return VirtualMachine.Kind(rawValue: String(rest.prefix { $0 != ":" }))
    }

    private func part(for machine: VirtualMachine, cutoff: Date, safety: PathSafety) -> DeveloperPart? {
        guard FSScan.exists(machine.location) else { return nil }
        let volume = otherVolume(machine.location)
        let inHome = DeveloperPaths.isInside(machine.location, env.home)
        let method: CleanMethod
        if let tool = machine.kind.tool {
            // A machine with a tool is removed by that tool or not at all. Inside the home
            // folder it has to be on the home folder's disk, as everything Sauber touches.
            guard let arguments = machine.removal, !(inHome && volume != nil) else { return nil }
            method = .command(tool: tool, arguments: arguments)
        } else {
            // Sauber moves files only below the home folder and on its disk.
            guard inHome, volume == nil, safety.isSafe(machine.location, method: .trash, machineFiles: true) else { return nil }
            method = .trash
        }
        let measure = FSScan.measure(machine.location)
        let bytes = measure.bytes > 0 ? measure.bytes : (machine.toolBytes ?? 0)
        guard bytes > 0 else { return nil }
        let changed = Self.lastChanged(machine.location, measure: measure)
        return DeveloperPart(
            id: Self.partID(machine), title: machine.name, paths: [machine.location], method: method, bytes: bytes,
            items: 1, stale: changed.map { $0 < cutoff } ?? false, modified: changed,
            requiresClosedApps: machine.kind.ownerApps, volume: volume, removesMachineFiles: method == .trash)
    }

    private func row(_ kind: VirtualMachine.Kind, _ parts: [DeveloperPart], volume: String?, days: Int) -> DeveloperRow {
        let stale = parts.filter(\.stale).count
        // Three numbers: the middle one decides how "machines" reads, the others are put in as text.
        var detail = kind == .diskImage
            ? L("\(String(stale)) of \(parts.count) disk images not changed in \(String(days)) days")
            : L("\(String(stale)) of \(parts.count) machines not started in \(String(days)) days")
        if let volume { detail += " · " + L("on \(volume)") }

        let evidence: String
        var happens: String
        if let tool = kind.tool {
            let command = tool + " delete"
            evidence = kind == .lume ? "lume delete <name> --storage <place> --force" : command + " <name>"
            happens = L("Each machine is removed with `\(command)`, never by deleting its files. Machines that are running are left out.")
        } else {
            evidence = Set(parts.compactMap { $0.paths.first.map { env.display($0.deletingLastPathComponent()) } }).sorted().joined(separator: " ")
            happens = kind == .diskImage
                ? L("Each disk image is moved to the Trash, where it stays until you empty it.")
                : L("Each machine is moved to the Trash, where it stays until you empty it. Machines that are running are left out.")
        }
        if let volume { happens += " " + L("That frees space on \(volume), not on this Mac's own disk.") }
        let why = kind == .diskImage
            ? L("Disk files of virtual machines that belong to no machine Sauber could find. Each may hold a whole system with documents in it, so Sauber never selects one for you.")
            : L("Each is a whole computer with its own system and documents. Nothing brings one back once it is removed, so Sauber never selects one for you.")
        return DeveloperRow(
            id: Self.partPrefix + kind.rawValue + (volume.map { "@" + $0 } ?? ""), title: kind.rowTitle, detail: detail,
            evidence: evidence, layout: .twoLine, parts: parts, holdsData: true, showsTotal: true,
            blocked: kind.tool == nil ? DeveloperApps.blocked(kind.ownerApps, env) : nil, why: why, whatHappens: happens)
    }

    /// Installer images in the folders of tools that make machines. They can be downloaded
    /// again, so the ones nobody touched for a while are selected.
    private func installerRow(_ files: [URL], cutoff: Date, days: Int, safety: PathSafety) -> DeveloperRow? {
        let exclusions = exclusions
        var parts: [DeveloperPart] = []
        var seen = Set<String>()
        for file in files where seen.insert(file.path).inserted {
            guard !exclusions.covers(file), safety.isSafe(file, method: .delete) else { continue }
            let bytes = Self.allocatedBytes(file)
            guard bytes > 0 else { continue }
            // The day it was downloaded. macOS does not keep the day a file was last read.
            let used = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            parts.append(DeveloperPart(
                id: Self.installerPrefix + file.path, title: file.lastPathComponent, paths: [file], method: .delete,
                bytes: bytes, items: 1, stale: used.map { $0 < cutoff } ?? false, modified: used))
        }
        guard !parts.isEmpty else { return nil }
        parts.sort { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
        let stale = parts.filter(\.stale).count
        let folders = Set(parts.compactMap { $0.paths.first.map { env.display($0.deletingLastPathComponent()) } }).sorted()
        return DeveloperRow(
            id: "vm.installers", title: L("Installer images for virtual machines"),
            detail: L("\(String(stale)) of \(parts.count) images older than \(String(days)) days"),
            evidence: folders.joined(separator: " "), layout: .twoLine, parts: parts, showsTotal: true,
            why: L("System images a tool downloaded to make virtual machines from. The tool downloads one again when it needs it."),
            whatHappens: L("Images that were downloaded more than \(days) days ago are deleted. The machines made from them stay as they are."))
    }

    // MARK: - Right before a clean

    /// Why a machine must be left alone after all, or nil when it may go. Time has passed
    /// since the scan: the tool is asked again in `listings`, and the running programs in
    /// `running`.
    func problem(with part: DeveloperPart, listings: MachineListings) -> String? {
        guard let kind = Self.kind(of: part), let location = part.paths.first else { return nil }
        guard let running else { return L("Sauber could not check which programs are running") }
        guard FSScan.exists(location) else { return L("it is no longer there") }
        var machine = VirtualMachine(kind: kind, name: part.title, location: location)
        if kind.tool != nil {
            guard case .command(_, let arguments) = part.method, arguments.count >= 2 else { return L("it is no longer there") }
            guard let listed = listings.machines(kind) else {
                return L("\(kind.toolName) could not list its machines again")
            }
            guard let now = listed.first(where: { $0.name == arguments[1] && Self.key($0.location) == Self.key(location) }) else {
                return L("it is no longer there")
            }
            machine = now
        }
        if isRunning(machine, lines: running, commands: CommandText(running)) { return L("it is running") }
        if part.stale, let known = part.modified,
           let changed = Self.lastChanged(location, measure: FSScan.measure(location)),
           changed > known.addingTimeInterval(1) {
            return L("it was used since the scan")
        }
        return nil
    }
}
