import Foundation

/// A simulator runtime as `xcrun simctl runtime list -j` describes it: one whole system,
/// such as iOS 27.2, that simulator devices run.
struct SimulatorRuntime: Sendable, Equatable {
    /// The key simctl lists it under and deletes it by: a UUID.
    var key: String
    /// "com.apple.CoreSimulator.SimRuntime.iOS-27-2": what devices name as their runtime.
    var identifier: String
    /// "com.apple.platform.iphonesimulator"
    var platform: String
    var versionText: String
    var version: [Int]
    var build: String
    /// "Ready" when it is installed and usable.
    var state: String
    var deletable: Bool
    var bytes: Int64
    var lastUsed: Date?

    /// Reads simctl's answer. Nil when it is not the JSON Sauber knows.
    static func parse(_ data: Data) -> [SimulatorRuntime]? {
        guard let listing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var out: [SimulatorRuntime] = []
        for key in listing.keys.sorted() {
            guard let entry = listing[key] as? [String: Any], let identifier = entry["runtimeIdentifier"] as? String else { continue }
            let text = entry["version"] as? String ?? ""
            let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
            let numbers = pieces.compactMap { Int($0) }
            let used = (entry["lastUsedAt"] as? String).flatMap { plain.date(from: $0) ?? fractional.date(from: $0) }
            out.append(SimulatorRuntime(
                key: key, identifier: identifier, platform: entry["platformIdentifier"] as? String ?? "",
                versionText: text, version: numbers.count == pieces.count ? numbers : [],
                build: entry["build"] as? String ?? "", state: entry["state"] as? String ?? "",
                deletable: entry["deletable"] as? Bool ?? false, bytes: (entry["sizeBytes"] as? NSNumber)?.int64Value ?? 0,
                lastUsed: used))
        }
        return out
    }

    /// "iOS 27.2 (24B8117)"
    var name: String {
        let system = SimulatorDevice.runtimeName(identifier)
        return build.isEmpty ? system : "\(system) (\(build))"
    }
}

extension XcodeScanner {
    static let runtimePrefix = "xcode.runtimes."
    static let simulatorApp = "com.apple.iphonesimulator"

    /// The simulator runtimes there are right now, or nil when simctl does not say. An
    /// Xcode from before runtimes were downloads of their own does not know the command.
    func listRuntimes() async -> [SimulatorRuntime]? {
        guard let output = await tools.run("xcrun", ["simctl", "runtime", "list", "-j"], timeout: 30) else { return nil }
        return SimulatorRuntime.parse(output.stdout)
    }

    /// Every runtime that can be deleted is listed. One is selected only when no simulator
    /// device is made for it, nothing used it for a while, and a newer one of its platform
    /// is installed.
    func runtimes(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DeveloperRow? {
        guard hasXcode(), tools.has("xcrun") else { return nil }
        progress("xcrun simctl runtime list")
        guard let all = await listRuntimes() else { return nil }
        let devices = await listDevices()
        let days = context.settings.value.staleSimulatorDays
        let cutoff = context.env.now().addingTimeInterval(-Double(days) * 86_400)

        var parts: [DeveloperPart] = []
        // The key becomes an argument of `simctl runtime delete`; anything that is not a UUID is skipped.
        for runtime in all where runtime.state == "Ready" && runtime.deletable && UUID(uuidString: runtime.key) != nil && runtime.bytes > 0 {
            let inUse = devices.map { $0.contains { $0.runtimeID == runtime.identifier } } ?? true
            let unused = runtime.lastUsed.map { $0 < cutoff } ?? false
            let hasNewer = !runtime.version.isEmpty && all.contains {
                $0.platform == runtime.platform && $0.state == "Ready" && DeviceSupportFolder.isNewer($0.version, than: runtime.version)
            }
            parts.append(DeveloperPart(
                id: Self.runtimePrefix + runtime.key, title: L("\(runtime.name) simulator runtime"), paths: [],
                method: .command(tool: "xcrun", arguments: ["simctl", "runtime", "delete", runtime.key]),
                bytes: runtime.bytes, items: 1, stale: !inUse && unused && hasNewer, modified: runtime.lastUsed))
        }
        guard !parts.isEmpty else { return nil }
        parts.sort { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
        let stale = parts.filter(\.stale).count
        return DeveloperRow(
            id: "xcode.runtimes", title: L("Simulator runtimes"),
            detail: L("\(String(stale)) of \(parts.count) runtimes have no simulator and were not used in \(String(days)) days"),
            evidence: "xcrun simctl runtime delete <runtime>", layout: .twoLine, parts: parts, showsTotal: true,
            why: L("Each is a whole system for simulators to run, about 8 GB. Xcode downloads one again from Settings, Components."),
            whatHappens: L("Each runtime is removed with `xcrun simctl runtime delete`. Simulators made for it stay and show as unavailable until it is installed again."))
    }

    /// Caches of the simulators, and the simulator devices Xcode makes by itself for
    /// previews and for tests that run side by side. Xcode makes all of them again.
    func simulatorCaches() -> DeveloperRow? {
        guard hasXcode(), tools.has("xcrun") else { return nil }
        let env = context.env
        let closed = [DeveloperApps.xcode, Self.simulatorApp]
        let safety = PathSafety(env: env)
        let exclusions = DeveloperExclusions(env: env, settings: context.settings.value)
        let folders: [(id: String, path: String, title: String)] = [
            ("caches", "~/Library/Developer/CoreSimulator/Caches", L("Simulator caches")),
            ("previews", "~/Library/Developer/Xcode/UserData/Previews/Simulator Devices", L("Simulators of Xcode previews")),
            ("testClones", "~/Library/Developer/XCTestDevices", L("Simulator clones of test runs")),
        ]
        let parts = folders.compactMap { folder -> DeveloperPart? in
            let url = env.expand(folder.path)
            guard FSScan.isFolder(url), safety.isSafe(url, method: .deleteContents) else { return nil }
            return DeveloperPaths.emptying(
                url, id: "xcode.simulatorCaches." + folder.id, title: folder.title, exclusions: exclusions,
                requiresClosedApps: closed)
        }
        guard !parts.isEmpty else { return nil }
        return DeveloperRow(
            id: "xcode.simulatorCaches", title: L("Simulator caches, previews and test clones"),
            detail: L("Caches, and the simulators Xcode makes for previews and tests"),
            evidence: parts.compactMap { $0.paths.first.map(env.display) }.joined(separator: " "), layout: .twoLine, parts: parts,
            blocked: DeveloperApps.blocked(closed, env),
            why: L("What the simulators cache, and the copies of simulators Xcode makes by itself for previews and for tests that run side by side. Xcode makes them again when it needs them."),
            whatHappens: L("The folders are emptied. Your own simulators are not touched. Xcode and Simulator have to be closed."))
    }
}
