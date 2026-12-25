import Darwin
import Foundation

/// What an uninstall, a reset or a removal of leftovers did.
public struct AppActionResult: Sendable {
    public var summary = CleanSummary()
    /// The apps whose bundle went to the Trash, by ID.
    public var removedApps: Set<String> = []
    /// App ID → the parts of it that went.
    public var removedParts: [String: Set<String>] = [:]
    public var removedLeftovers: Set<String> = []
    /// What did not work, as sentences to show the user.
    public var problems: [String] = []

    public init() {}

    public mutating func merge(_ other: AppActionResult) {
        summary.merge(other.summary)
        removedApps.formUnion(other.removedApps)
        for (id, parts) in other.removedParts { removedParts[id, default: []].formUnion(parts) }
        removedLeftovers.formUnion(other.removedLeftovers)
        problems += other.problems
    }
}

/// Uninstalls apps, resets them and removes leftovers.
///
/// Everything in the user's folders goes to the Trash through the clean engine, which checks
/// every path and notes it for putting back. Files in /Library are removed by the helper
/// tool, which has its own checks. Nothing is removed any other way.
public struct ApplicationsCleaner: Sendable {
    public let context: AppContext
    /// Forgets the privacy permissions macOS holds for a bundle ID. Nil where there is no
    /// real system to ask (tests, the demo).
    public let resetPermissions: (@Sendable (String) async -> Void)?

    public init(context: AppContext) {
        self.init(context: context, resetPermissions: Self.liveResetPermissions(context.env))
    }

    public init(context: AppContext, resetPermissions: (@Sendable (String) async -> Void)?) {
        self.context = context
        self.resetPermissions = resetPermissions
    }

    // MARK: - Uninstall

    /// Moves each app and its ticked parts to the Trash.
    public func uninstall(_ apps: [(app: InstalledApp, parts: Set<String>)], dryRun: Bool = false) async -> AppActionResult {
        var result = AppActionResult()
        for (app, parts) in apps {
            if Task.isCancelled { break }
            result.merge(await uninstall(app, parts: parts, dryRun: dryRun))
        }
        return result
    }

    /// Moves the app to the Trash, then the parts of it that are ticked, then asks macOS to
    /// forget its permissions. The app goes first: if it cannot be moved, its data stays
    /// where it is, so a failed uninstall never leaves an app without its data.
    public func uninstall(_ app: InstalledApp, parts selected: Set<String>, dryRun: Bool = false) async -> AppActionResult {
        var result = AppActionResult()
        guard !context.isDemo else { return result }
        if let why = app.protection {
            result.problems.append("\(app.name) was left alone: \(why.prefix(1).lowercased() + why.dropFirst()).")
            return result
        }
        if context.env.isRunning(app.bundleID) {
            result.problems.append("\(app.name) is open. Quit it, then try again.")
            return result
        }
        // What is at the path must still be the app that was scanned.
        guard let now = AppBundleReader.info(app.url), now.bundleID == app.bundleID else {
            result.problems.append("\(app.name) has changed since the scan. Scan again before removing it.")
            return result
        }

        let request = CleanRequest(
            id: app.id + "#bundle", section: .applications, title: app.name, paths: [app.url], method: .trash,
            requiresClosedApps: [app.bundleID])
        let first = await context.engine.run([request], dryRun: dryRun, logTitle: "Uninstall \(app.name)")
        result.summary.merge(first)
        let outcome = first.outcomes.first
        let clean = outcome.map { $0.skipped == nil && $0.failures.isEmpty } ?? false
        guard dryRun ? clean : (clean && !FSScan.exists(app.url)) else {
            result.problems.append(Self.explain(outcome, app: app))
            return result
        }
        result.removedApps.insert(app.id)
        result.removedParts[app.id, default: []].formUnion(app.parts.filter { $0.kind == .bundle }.map(\.id))

        let data = app.parts.filter { selected.contains($0.id) && $0.kind != .bundle }
        await remove(data, of: app, logTitle: "Uninstall \(app.name): its data", dryRun: dryRun, into: &result)

        // Best effort: if it fails, the permissions simply stay listed in System Settings.
        if !dryRun, !app.hasOtherCopy, Self.isPlainBundleID(app.bundleID) {
            await resetPermissions?(app.bundleID)
        }
        return result
    }

    // MARK: - Reset

    /// Moves the app's own data to the Trash and keeps the app: it starts again as new.
    /// The user's documents are never part of a reset.
    public func reset(_ app: InstalledApp, parts selected: Set<String>, dryRun: Bool = false) async -> AppActionResult {
        var result = AppActionResult()
        guard !context.isDemo else { return result }
        if let why = app.protection {
            result.problems.append("\(app.name) was left alone: \(why.prefix(1).lowercased() + why.dropFirst()).")
            return result
        }
        if context.env.isRunning(app.bundleID) {
            result.problems.append("\(app.name) is open. Quit it, then try again.")
            return result
        }
        let data = app.parts.filter { selected.contains($0.id) && $0.isAppData }
        await remove(data, of: app, logTitle: "Reset \(app.name)", dryRun: dryRun, into: &result)
        return result
    }

    // MARK: - Leftovers

    public func removeLeftovers(_ leftovers: [Leftover], dryRun: Bool = false) async -> AppActionResult {
        var result = AppActionResult()
        guard !context.isDemo, !leftovers.isEmpty else { return result }

        // The app may have been installed again since the scan. Then these are its files.
        let env = context.env
        let installed = ApplicationsScanner.folders
            .flatMap { AppBundleReader.bundles(in: env.expand($0)) }
            .compactMap { AppBundleReader.info($0)?.bundleID }
        let isRegistered = ApplicationsProbes.standard(for: env).isRegistered
        let leftovers = leftovers.filter { leftover in
            let back = installed.contains { LeftoverFinder.related($0, leftover.id) } || isRegistered(leftover.id)
            if back { result.problems.append("\(leftover.id) was left alone: its app is installed again.") }
            return !back
        }
        guard !leftovers.isEmpty else { return result }

        let requests = leftovers.map { leftover in
            CleanRequest(
                id: "leftover:" + leftover.id, section: .applications, title: "Leftovers of \(leftover.id)",
                paths: leftover.places.map(\.url), method: .trash, requiresClosedApps: [leftover.id])
        }
        let summary = await context.engine.run(requests, dryRun: dryRun, logTitle: "Remove leftovers")
        result.summary.merge(summary)
        for (leftover, outcome) in zip(leftovers, summary.outcomes) {
            if let skipped = outcome.skipped {
                result.problems.append("\(leftover.id) was left alone: \(skipped).")
            } else if let failure = outcome.failures.first {
                result.problems.append("\(leftover.id) could not be moved to the Trash: \(failure)")
            }
            let gone = dryRun
                ? outcome.skipped == nil && outcome.failures.isEmpty
                : leftover.places.allSatisfy { !FSScan.exists($0.url) }
            if gone { result.removedLeftovers.insert(leftover.id) }
        }
        return result
    }

    // MARK: - The work

    /// Removes parts of an app: through the engine for the user's folders, through the
    /// helper for /Library. Parts Sauber marked as kept are skipped whatever was ticked.
    private func remove(
        _ parts: [AppPart], of app: InstalledApp, logTitle: String, dryRun: Bool, into result: inout AppActionResult
    ) async {
        let allowed = parts.filter { $0.blocked == nil }
        let own = allowed.filter { !$0.needsHelper }
        let system = allowed.filter(\.needsHelper)

        if !own.isEmpty {
            let requests = own.map { part in
                CleanRequest(
                    id: app.id + "#" + part.id, section: .applications, title: "\(app.name): \(part.title)",
                    paths: part.paths, method: .trash, requiresClosedApps: [app.bundleID])
            }
            let summary = await context.engine.run(requests, dryRun: dryRun, logTitle: logTitle)
            result.summary.merge(summary)
            for (part, outcome) in zip(own, summary.outcomes) {
                if let skipped = outcome.skipped {
                    result.problems.append("\(part.title) of \(app.name) stayed: \(skipped).")
                } else if let failure = outcome.failures.first {
                    result.problems.append("\(part.title) of \(app.name) could not be moved to the Trash: \(failure)")
                }
                let gone = dryRun
                    ? outcome.skipped == nil && outcome.failures.isEmpty
                    : part.paths.allSatisfy { !FSScan.exists($0) }
                if gone { result.removedParts[app.id, default: []].insert(part.id) }
            }
        }

        for part in system {
            var outcome = CleanOutcome(id: app.id + "#" + part.id, section: .applications, title: "\(app.name): \(part.title)")
            if dryRun {
                outcome.freedBytes = part.bytes
                outcome.removedItems = part.paths.count
                result.removedParts[app.id, default: []].insert(part.id)
            } else {
                var details: [ActivityDetail] = []
                for path in part.paths {
                    let size = FSScan.measure(path).bytes
                    do {
                        let reply = try await context.helper.run(.removeSystemLeftover(path: path.path))
                        if reply.ok {
                            outcome.freedBytes += size
                            outcome.removedItems += 1
                            details.append(ActivityDetail(path: context.env.display(path), bytes: size))
                        } else {
                            outcome.failures.append("\(context.env.display(path)): \(reply.output)")
                        }
                    } catch {
                        outcome.failures.append("\(context.env.display(path)): \(error)")
                    }
                }
                if let failure = outcome.failures.first {
                    result.problems.append("System files of \(app.name) stayed: \(failure)")
                } else {
                    result.removedParts[app.id, default: []].insert(part.id)
                }
                if !details.isEmpty {
                    await context.log.record(ActivityEntry(
                        kind: .uninstall, title: "\(logTitle): system files",
                        result: "\(ByteFormat.string(outcome.freedBytes)) cleared, \(ByteFormat.count(outcome.removedItems)) items",
                        bytes: outcome.freedBytes, items: outcome.removedItems, details: details))
                }
            }
            result.summary.freedBytes += outcome.freedBytes
            result.summary.removedItems += outcome.removedItems
            result.summary.outcomes.append(outcome)
        }
    }

    /// Why an app stayed, in words that say what to do next.
    static func explain(_ outcome: CleanOutcome?, app: InstalledApp) -> String {
        if let skipped = outcome?.skipped { return "\(app.name) was not moved: \(skipped)." }
        // Apps the App Store or an installer put in /Applications belong to the system
        // administrator. Finder asks for a password to move them; Sauber cannot.
        if access(app.url.path, W_OK) != 0 {
            return "\(app.name) belongs to the administrator of this Mac, so Sauber could not move it. "
                + "Drag it to the Trash in Finder, which asks for your password. Nothing of it was removed."
        }
        if let failure = outcome?.failures.first { return "\(app.name) could not be moved to the Trash: \(failure)" }
        return "\(app.name) could not be moved to the Trash."
    }

    /// A bundle ID made only of letters, digits, dots, hyphens and underscores: the only
    /// kind that is handed to a command.
    static func isPlainBundleID(_ id: String) -> Bool {
        guard let first = id.first, first.isLetter || first.isNumber else { return false }
        return id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
    }

    /// `tccutil reset All <bundle ID>`, on the real system only.
    static func liveResetPermissions(_ env: SystemEnvironment) -> (@Sendable (String) async -> Void)? {
        guard env.isRealRoot, !env.isDemo, let tool = env.tool("tccutil") else { return nil }
        return { bundleID in
            _ = try? await ProcessRunner.run(tool, ["reset", "All", bundleID], timeout: 15)
        }
    }
}
