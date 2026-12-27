import Foundation

/// A simulator device as `xcrun simctl list devices -j` describes it.
struct SimulatorDevice: Sendable, Equatable {
    var udid: String
    var name: String
    /// "iOS 27.2", read from the runtime the device is listed under.
    var runtime: String
    /// "Shutdown", "Booted", …
    var state: String
    /// False while the Xcode in use has no runtime for the device. Selecting another Xcode or
    /// waiting for the runtime to be mounted brings it back, so this alone says nothing about
    /// whether the device is still wanted.
    var isAvailable: Bool
    var lastUsed: Date?
    var dataPath: String?
    /// "com.apple.CoreSimulator.SimRuntime.iOS-27-2", as simctl names the runtime.
    var runtimeID = ""

    /// Reads simctl's answer. Nil when it is not the JSON Sauber knows.
    static func parse(_ data: Data) -> [SimulatorDevice]? {
        struct Listing: Decodable {
            struct Device: Decodable {
                var udid: String
                var name: String?
                var state: String?
                var isAvailable: Bool?
                var lastUsedAt: String?
                var dataPath: String?
            }
            var devices: [String: [Device]]
        }
        guard let listing = try? JSONDecoder().decode(Listing.self, from: data) else { return nil }
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var out: [SimulatorDevice] = []
        for runtime in listing.devices.keys.sorted() {
            for d in listing.devices[runtime] ?? [] {
                let used = d.lastUsedAt.flatMap { plain.date(from: $0) ?? fractional.date(from: $0) }
                out.append(SimulatorDevice(
                    udid: d.udid, name: d.name ?? L("Simulator"), runtime: runtimeName(runtime),
                    state: d.state ?? "", isAvailable: d.isAvailable ?? true, lastUsed: used, dataPath: d.dataPath,
                    runtimeID: runtime))
            }
        }
        return out
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-27-2" → "iOS 27.2".
    static func runtimeName(_ identifier: String) -> String {
        let last = identifier.split(separator: ".").last.map(String.init) ?? identifier
        let parts = last.split(separator: "-").map(String.init)
        guard let platform = parts.first else { return identifier }
        let numbers = parts.dropFirst().prefix { Int($0) != nil }
        return numbers.isEmpty ? platform : platform + " " + numbers.joined(separator: ".")
    }

    /// Whether "Stale only" offers the device: it is shut down and was not booted for `days`.
    /// A device that was never booted counts from the day it was created. With no date at all
    /// it is left alone.
    func isStale(created: Date?, now: Date, days: Int) -> Bool {
        guard state == "Shutdown" else { return false }
        guard let last = lastUsed ?? created else { return false }
        return last < now.addingTimeInterval(-Double(days) * 86_400)
    }
}

/// A folder of device support files: debug symbols for one system version.
struct DeviceSupportFolder: Sendable, Equatable {
    var url: URL
    var platform: String
    /// The system version as numbers, [27, 2, 1], or nil when the name has none.
    var version: [Int]?
    var versionText: String

    /// Reads the version out of a folder name such as "iPhone18,2 27.2.1 (24B156)" or
    /// "16.4 (20E247) arm64e": the number that stands right before the build in brackets.
    static func version(in name: String) -> (numbers: [Int], text: String)? {
        guard let bracket = name.firstIndex(of: "(") else { return nil }
        let before = name[..<bracket].split(separator: " ")
        guard let text = before.last.map(String.init) else { return nil }
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = pieces.compactMap { Int($0) }
        guard !numbers.isEmpty, numbers.count == pieces.count else { return nil }
        return (numbers, text)
    }

    static func isNewer(_ a: [Int], than b: [Int]) -> Bool {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

/// Finds what Xcode leaves behind: DerivedData, simulator devices and device support files.
struct XcodeScanner: Sendable {
    let context: AppContext
    let tools: DeveloperTools

    static let deviceSupportPlatforms = ["iOS", "watchOS", "tvOS", "visionOS", "xrOS", "macOS"]

    init(context: AppContext) {
        self.context = context
        self.tools = DeveloperTools(env: context.env)
    }

    func scan(progress: @escaping @Sendable (String) -> Void) async -> (rows: [DeveloperRow], notes: [String]) {
        async let derived = derivedData(progress: progress)
        async let sims = simulators(progress: progress)
        async let support = deviceSupport(progress: progress)
        async let systems = runtimes(progress: progress)
        let (a, b, c, d) = await (derived, sims, support, systems)
        return ([a, b.row, d, simulatorCaches(), c].compactMap { $0 }, b.note.map { [$0] } ?? [])
    }

    private var exclusions: DeveloperExclusions {
        DeveloperExclusions(env: context.env, settings: context.settings.value)
    }

    // MARK: - DerivedData

    static let usualDerivedData = "~/Library/Developer/Xcode/DerivedData"

    /// Where Xcode keeps DerivedData: its usual place, or the folder set in Xcode's
    /// Locations settings when that is a full path below the home folder.
    func derivedDataFolder() -> URL {
        let env = context.env
        let usual = env.expand(Self.usualDerivedData)
        let prefs = env.expand("~/Library/Preferences/com.apple.dt.Xcode.plist")
        guard let data = try? Data(contentsOf: prefs),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let custom = plist["IDECustomDerivedDataLocation"] as? String, custom.hasPrefix("/")
        else { return usual }
        let url = URL(fileURLWithPath: custom).standardizedFileURL
        return DeveloperPaths.isInside(url, env.home) && url.path != env.home.standardizedFileURL.path ? url : usual
    }

    func derivedData(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DeveloperRow? {
        let env = context.env
        let folder = derivedDataFolder()
        guard FSScan.isFolder(folder) else { return nil }
        progress(env.display(folder))
        let closed = [DeveloperApps.xcode]
        let safety = PathSafety(env: env)
        let isUsual = folder.path == env.expand(Self.usualDerivedData).standardizedFileURL.path
        let part: DeveloperPart
        if isUsual {
            guard safety.isSafe(folder, method: .deleteContents), let whole = DeveloperPaths.emptying(
                folder, id: "xcode.derivedData", title: "DerivedData", exclusions: exclusions, requiresClosedApps: closed)
            else { return nil }
            part = whole
        } else {
            // A folder chosen in Xcode's settings can hold other things too, even the
            // projects themselves. Only what Xcode put there goes.
            let own = FSScan.children(folder).filter {
                Self.isXcodesOwn($0.lastPathComponent) && FSScan.isFolder($0) && !exclusions.touches($0)
                    && safety.isSafe($0, method: .delete)
            }
            let measure = own.reduce(FSMeasure.zero) { var m = $0; m.add(FSScan.measure($1)); return m }
            guard measure.bytes > 0, measure.files > 0 else { return nil }
            part = DeveloperPart(
                id: "xcode.derivedData", title: "DerivedData", paths: own, method: .delete, bytes: measure.bytes,
                items: measure.files, modified: measure.newest, requiresClosedApps: closed)
        }

        // Every project gets a folder "Name-<hash>"; the rest are caches all projects share.
        let projects = FSScan.children(folder).filter {
            FSScan.isFolder($0) && Self.isProjectFolder($0.lastPathComponent)
        }.count
        let detail: String = switch projects {
        case 0: L("Module and index caches Xcode shares between projects")
        default: L("Build products and indexes for \(projects) projects")
        }
        return DeveloperRow(
            id: "xcode.derivedData", title: "DerivedData", detail: detail, evidence: env.display(folder),
            layout: .twoLine, parts: [part],
            blocked: DeveloperApps.blocked(closed, env),
            why: L("Xcode's build products and indexes. It rebuilds them the next time a project is opened."),
            whatHappens: isUsual
                ? L("The folder is emptied. Xcode has to be closed.")
                : L("The folders Xcode made in it are removed, nothing else. Xcode has to be closed."))
    }

    /// "Kav-ecnkgsqhmomozkhdahfbewbcvpcy": a project's name, a dash and 28 letters.
    static func isProjectFolder(_ name: String) -> Bool {
        guard let dash = name.lastIndex(of: "-"), dash > name.startIndex else { return false }
        let hash = name[name.index(after: dash)...]
        return hash.count == 28 && hash.allSatisfy { ("a"..."z").contains($0) }
    }

    /// Whether Xcode itself makes a folder of this name in DerivedData.
    static func isXcodesOwn(_ name: String) -> Bool {
        isProjectFolder(name) || [
            "ModuleCache", "ModuleCache.noindex", "SymbolCache", "SymbolCache.noindex", "SDKStatCaches.noindex",
            "CompilationCache.noindex", "SDKExplicitPrecompiledModules",
        ].contains(name)
    }

    // MARK: - Simulators

    /// Whether Xcode is on this Mac. `/usr/bin/xcrun` exists without it, and running it
    /// then asks the user to install developer tools, so simctl is only asked when it is.
    func hasXcode() -> Bool {
        let env = context.env
        return FSScan.exists(env.expand("/var/db/xcode_select_link"))
            || FSScan.isFolder(env.expand("/Applications/Xcode.app"))
            || FSScan.isFolder(env.expand("/Applications/Xcode-beta.app"))
    }

    /// The simulator devices there are right now, or nil when simctl does not say.
    func listDevices() async -> [SimulatorDevice]? {
        guard let output = await tools.run("xcrun", ["simctl", "list", "devices", "-j"], timeout: 30) else { return nil }
        return SimulatorDevice.parse(output.stdout)
    }

    func simulators(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> (row: DeveloperRow?, note: String?) {
        let env = context.env
        let days = context.settings.value.staleSimulatorDays
        let devicesFolder = env.expand("~/Library/Developer/CoreSimulator/Devices")
        guard FSScan.isFolder(devicesFolder), !exclusions.covers(devicesFolder), hasXcode(), tools.has("xcrun") else {
            return (nil, nil)
        }
        progress(env.display(devicesFolder))
        guard let devices = await listDevices() else {
            return (nil, L("The simulators could not be listed, so none are offered."))
        }

        let now = env.now()
        var parts: [DeveloperPart] = []
        for device in devices where device.state == "Shutdown" {
            // The UDID becomes an argument of `simctl delete`; anything that is not one is skipped.
            guard UUID(uuidString: device.udid) != nil else { continue }
            let folder = devicesFolder.appendingPathComponent(device.udid)
            guard FSScan.isFolder(folder), !exclusions.touches(folder) else { continue }
            // The folder measured has to be the one simctl says the device lives in.
            if let dataPath = device.dataPath {
                let named = URL(fileURLWithPath: dataPath).deletingLastPathComponent().resolvingSymlinksInPath()
                guard named.path == folder.resolvingSymlinksInPath().path else { continue }
            }
            let created = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            let stale = device.isStale(created: created, now: now, days: days)
            let measure = FSScan.measure(folder)
            parts.append(DeveloperPart(
                id: "xcode.simulators." + device.udid, title: L("Simulator \(device.name) (\(device.runtime))"),
                paths: [folder], method: .command(tool: "xcrun", arguments: ["simctl", "delete", device.udid]),
                bytes: measure.bytes, items: max(measure.files, 1), stale: stale,
                modified: device.lastUsed ?? created))
        }
        guard !parts.isEmpty else { return (nil, nil) }
        parts.sort { $0.bytes > $1.bytes }

        let stale = parts.filter(\.stale).count
        // Three numbers: the middle one decides how "devices" reads, the others are put in as text.
        let detail = L("\(String(stale)) of \(parts.count) devices not booted in \(String(days)) days")
        let row = DeveloperRow(
            id: "xcode.simulators", title: L("Simulators"), detail: detail, evidence: "xcrun simctl delete <device>",
            layout: .twoLine, parts: parts, showsTotal: true,
            why: L("Simulator devices that nobody booted for \(days) days. Xcode creates a new one in seconds."),
            whatHappens: L("Each device is removed with `xcrun simctl delete`, never by deleting its folder. Devices that are running are left out."))
        return (row, nil)
    }

    // MARK: - Device support

    func deviceSupportFolders() -> [DeviceSupportFolder] {
        let env = context.env
        var out: [DeviceSupportFolder] = []
        for platform in Self.deviceSupportPlatforms {
            let folder = env.expand("~/Library/Developer/Xcode/\(platform) DeviceSupport")
            guard FSScan.isFolder(folder) else { continue }
            for child in FSScan.children(folder) where FSScan.isFolder(child) && !exclusions.touches(child) {
                let v = DeviceSupportFolder.version(in: child.lastPathComponent)
                out.append(DeviceSupportFolder(
                    url: child, platform: platform, version: v?.numbers, versionText: v?.text ?? child.lastPathComponent))
            }
        }
        return out
    }

    /// The newest version of each platform stays; the rest is offered. A folder whose name
    /// carries no version is never offered, because Sauber cannot tell how old it is.
    func deviceSupport(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DeveloperRow? {
        let env = context.env
        let method = CleanMethod.delete
        let safety = PathSafety(env: env)
        let folders = deviceSupportFolders().filter { $0.version != nil && safety.isSafe($0.url, method: method) }
        guard !folders.isEmpty else { return nil }
        progress("~/Library/Developer/Xcode/iOS DeviceSupport")

        var newest: [String: [Int]] = [:]
        for f in folders {
            guard let v = f.version else { continue }
            if let current = newest[f.platform], !DeviceSupportFolder.isNewer(v, than: current) { continue }
            newest[f.platform] = v
        }
        let measures = await FSScan.measure(all: folders.map(\.url))
        var parts: [DeveloperPart] = []
        var going: [(platform: String, text: String, version: [Int])] = []
        for (f, m) in zip(folders, measures) where m.bytes > 0 {
            guard let v = f.version, let top = newest[f.platform] else { continue }
            let stale = DeviceSupportFolder.isNewer(top, than: v)
            if stale { going.append((f.platform, f.versionText, v)) }
            parts.append(DeveloperPart(
                id: "xcode.deviceSupport." + f.platform + "." + f.url.lastPathComponent,
                title: L("\(f.platform) \(f.versionText) device support"), paths: [f.url], method: method,
                bytes: m.bytes, items: max(m.files, 1), stale: stale, modified: m.newest))
        }
        guard !parts.isEmpty else { return nil }
        parts.sort { $0.bytes > $1.bytes }

        let staying = folders.filter { f in f.version.map { v in newest[f.platform].map { !DeviceSupportFolder.isNewer($0, than: v) } ?? false } ?? false }
        let detail = Self.deviceSupportDetail(going: going, staying: staying)
        let evidence = Set(folders.map { env.display($0.url.deletingLastPathComponent()) }).sorted().joined(separator: " ")
        return DeveloperRow(
            id: "xcode.deviceSupport", title: L("Device support"), detail: detail, evidence: evidence, layout: .twoLine,
            parts: parts, showsTotal: true,
            why: L("Debug symbols copied from a device. Xcode copies them again when that system version is connected."),
            whatHappens: L("Symbols for older system versions are removed. The newest of each platform stays unless you select it too."))
    }

    /// "iOS 26.1 symbols go; iOS 27.2 stays".
    static func deviceSupportDetail(
        going: [(platform: String, text: String, version: [Int])], staying: [DeviceSupportFolder]
    ) -> String {
        guard !going.isEmpty else { return L("Only the newest symbols are here; they stay") }
        let platforms = Set(going.map(\.platform))
        guard platforms.count == 1, let platform = platforms.first else {
            let versions = Set(going.map { $0.platform + " " + $0.text }).count
            return L("Symbols for \(versions) older versions go; the newest of each platform stays")
        }
        var seen = Set<String>()
        let versions = going.sorted { DeviceSupportFolder.isNewer($0.version, than: $1.version) }
            .map(\.text).filter { seen.insert($0).inserted }
        // Each way the line can read is a sentence of its own.
        let first = "\(platform) \(versions[0])"
        let kept = staying.first { $0.platform == platform }.map { "\(platform) \($0.versionText)" }
        switch versions.count {
        case 1:
            return kept.map { L("\(first) symbols go; \($0) stays") } ?? L("\(first) symbols go; the newest stays")
        case 2:
            let second = versions[1]
            return kept.map { L("\(first) and \(second) symbols go; \($0) stays") } ?? L("\(first) and \(second) symbols go; the newest stays")
        default:
            let older = versions.count - 1
            return kept.map { L("\(first) and \(older) older symbols go; \($0) stays") } ?? L("\(first) and \(older) older symbols go; the newest stays")
        }
    }
}
