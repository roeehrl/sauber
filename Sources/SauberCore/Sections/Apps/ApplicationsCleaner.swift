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
        guard let now = recheck(app, into: &result) else { return result }
        let owned = owned(by: now, parts: app.parts.filter { selected.contains($0.id) })

        let request = CleanRequest(
            id: app.id + "#bundle", section: .applications, title: app.name, paths: [app.url], method: .trash,
            requiresClosedApps: [app.bundleID], isApplication: true)
        let first = await context.engine.run([request], dryRun: dryRun, logTitle: L("Uninstall \(app.name)"))
        result.summary.merge(first)
        let outcome = first.outcomes.first
        let clean = outcome.map { $0.skipped == nil && $0.failures.isEmpty } ?? false
        guard dryRun ? clean : (clean && !FSScan.exists(app.url)) else {
            let helper = access(app.url.path, W_OK) != 0 ? await context.helper.status() : nil
            result.problems.append(Self.explain(outcome, app: app, helper: helper))
            return result
        }
        result.removedApps.insert(app.id)
        result.removedParts[app.id, default: []].formUnion(app.parts.filter { $0.kind == .bundle }.map(\.id))

        let data = app.parts.filter { selected.contains($0.id) && $0.kind != .bundle }
        await remove(data, of: app, owned: owned, logTitle: L("Uninstall \(app.name): its data"), dryRun: dryRun, into: &result)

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
        guard let now = recheck(app, into: &result) else { return result }
        let data = app.parts.filter { selected.contains($0.id) && $0.isAppData }
        await remove(data, of: app, owned: owned(by: now, parts: data), logTitle: L("Reset \(app.name)"), dryRun: dryRun, into: &result)
        return result
    }

    // MARK: - Looking again

    /// The app as it is on the disk now, or nil with the reason in `result` when it must be
    /// left alone. The scan may be hours old: nothing it said is taken on trust.
    private func recheck(_ app: InstalledApp, into result: inout AppActionResult) -> AppBundleInfo? {
        func refuse(_ why: String) {
            result.problems.append(L("\(app.name) was left alone: \(Self.afterColon(why))."))
        }
        if let why = app.protection {
            refuse(why)
            return nil
        }
        if isOpen(app.bundleID) {
            result.problems.append(L("\(app.name) is open. Quit it, then try again."))
            return nil
        }
        // What is at the path must still be the app that was scanned.
        guard let now = AppBundleReader.info(app.url), now.bundleID == app.bundleID else {
            result.problems.append(L("\(app.name) has changed since the scan. Scan again before removing it."))
            return nil
        }
        if let why = ApplicationsScanner.protection(
            now, env: context.env, ownBundle: AppInfo.appBundleURL, exclusions: context.settings.value.exclusions) {
            refuse(why)
            return nil
        }
        return now
    }

    /// A reason as it reads after "was left alone: ". English starts it with a small letter;
    /// other languages keep it as it is written, since a capital there may belong to a noun.
    private static func afterColon(_ why: String) -> String {
        Localization.language == "en" ? why.prefix(1).lowercased() + why.dropFirst() : why
    }

    private func isOpen(_ bundleID: String) -> Bool {
        context.env.runningBundleIDs().contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    /// The paths that belong to this app and to no other installed app, worked out again from
    /// what is on the disk. Only these may go, whatever the report lists.
    private func owned(by info: AppBundleInfo, parts: [AppPart]) -> Set<String> {
        let env = context.env
        // ~/Documents is guarded by macOS: it is only read when something in it was ticked.
        let index = LibraryIndex(env: env, readGuardedFolders: parts.contains(where: \.isYourFiles))
        let footprint = AppFootprint(env: env, index: index, includeSystem: parts.contains(where: \.needsHelper))
        func paths(_ app: AppBundleInfo) -> Set<String> {
            Set(footprint.locate(app).filter { $0.kind != .bundle }.flatMap(\.paths).map(\.standardizedFileURL.path))
        }
        var mine = paths(info)
        let own = info.url.standardizedFileURL.path
        for other in AppBundleReader.allBundles(env) where other.standardizedFileURL.path != own {
            if let other = AppBundleReader.info(other) { mine.subtract(paths(other)) }
        }
        return mine
    }

    /// Why a part must stay after all, or nil when it may go.
    private func changed(_ part: AppPart, owned: Set<String>) -> String? {
        guard part.paths.allSatisfy({ owned.contains($0.standardizedFileURL.path) || !FSScan.exists($0) }) else {
            return L("it is no longer only this app's")
        }
        guard part.kind == .container || part.kind == .support else { return nil }
        let contents = AppFootprint.look(into: part.paths)
        if let inside = contents.protected { return L("it holds \(inside), which Sauber never removes") }
        if contents.documents, !part.hasDocuments { return L("it holds data that was not there at the scan") }
        return nil
    }

    // MARK: - Leftovers

    public func removeLeftovers(_ leftovers: [Leftover], dryRun: Bool = false) async -> AppActionResult {
        var result = AppActionResult()
        guard !context.isDemo, !leftovers.isEmpty else { return result }

        // The app may have been installed or opened again since the scan. Each one must pass
        // every check of the scan again, and only files the check finds now may go.
        let env = context.env
        let installed = AppBundleReader.allBundles(env).compactMap { AppBundleReader.info($0)?.bundleID }
            + AppBundleReader.componentIDs(env)
        let finder = LeftoverFinder(
            env: env, index: LibraryIndex(env: env, readGuardedFolders: false),
            exclusions: context.settings.value.exclusions,
            readContainers: AccessProbe.fullDiskAccess(env) != .missing, minimumBytes: 0,
            isRegistered: ApplicationsProbes.standard(for: env).isRegistered)
        let running = env.runningBundleIDs()
        let leftovers = leftovers.filter { leftover in
            let now = finder.find(installed: installed, running: running, only: leftover.id).first
            let found = Set((now?.places ?? []).map(\.url.standardizedFileURL.path))
            let same = now != nil && leftover.places.allSatisfy {
                found.contains($0.url.standardizedFileURL.path) || !FSScan.exists($0.url)
            }
            if !same {
                result.problems.append(L("\(leftover.id) was left alone: it has changed or is in use again since the scan. Scan again."))
            }
            return same
        }
        guard !leftovers.isEmpty else { return result }

        let requests = leftovers.map { leftover in
            CleanRequest(
                id: "leftover:" + leftover.id, section: .applications, title: L("Leftovers of \(leftover.id)"),
                paths: leftover.places.map(\.url), method: .trash, requiresClosedApps: [leftover.id])
        }
        let summary = await context.engine.run(requests, dryRun: dryRun, logTitle: L("Remove leftovers"))
        result.summary.merge(summary)
        for (leftover, outcome) in zip(leftovers, summary.outcomes) {
            if let skipped = outcome.skipped {
                result.problems.append(L("\(leftover.id) was left alone: \(skipped)."))
            } else if let failure = outcome.failures.first {
                result.problems.append(L("\(leftover.id) could not be moved to the Trash: \(failure)"))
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
        _ parts: [AppPart], of app: InstalledApp, owned: Set<String>, logTitle: String, dryRun: Bool,
        into result: inout AppActionResult
    ) async {
        let allowed = parts.filter { part in
            guard part.blocked == nil else { return false }
            guard let why = changed(part, owned: owned) else { return true }
            result.problems.append(L("\(part.title) of \(app.name) stayed: \(why)."))
            return false
        }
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
                    result.problems.append(L("\(part.title) of \(app.name) stayed: \(skipped)."))
                } else if let failure = outcome.failures.first {
                    result.problems.append(L("\(part.title) of \(app.name) could not be moved to the Trash: \(failure)"))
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
                    result.problems.append(L("System files of \(app.name) stayed: \(failure)"))
                } else {
                    result.removedParts[app.id, default: []].insert(part.id)
                }
                if !details.isEmpty {
                    await context.log.record(ActivityEntry(
                        kind: .uninstall, title: L("\(logTitle): system files"),
                        result: L("\(ByteFormat.string(outcome.freedBytes)) cleared, \(outcome.removedItems) items"),
                        bytes: outcome.freedBytes, items: outcome.removedItems, details: details))
                }
            }
            result.summary.freedBytes += outcome.freedBytes
            result.summary.removedItems += outcome.removedItems
            result.summary.outcomes.append(outcome)
        }
    }

    /// Why an app stayed, in words that say what to do next.
    /// `helper` is where the helper tool stands when the app belongs to the administrator,
    /// and nil when it does not.
    static func explain(_ outcome: CleanOutcome?, app: InstalledApp, helper: HelperStatus? = nil) -> String {
        if let skipped = outcome?.skipped { return L("\(app.name) was not moved: \(skipped).") }
        // Apps the App Store or an installer put in /Applications belong to the system
        // administrator. This account may not move them; Sauber's helper tool may.
        if let helper {
            let nothing = Localization.gap + L("Nothing of it was removed.")
            switch helper {
            case .notInstalled:
                return L("\(app.name) belongs to the administrator of this Mac. Sauber's helper tool moves such apps to the Trash: install it in Settings, General, then uninstall again.") + nothing
            case .needsApproval:
                return L("\(app.name) belongs to the administrator of this Mac. Sauber's helper tool moves such apps to the Trash, and it is waiting to be allowed in System Settings, Login Items. Allow it, then uninstall again.") + nothing
            case .installed:
                let why = outcome?.failures.first.map { Localization.gap + $0 } ?? ""
                return L("\(app.name) belongs to the administrator of this Mac, and the helper tool could not move it.") + why + nothing
            case .unavailable:
                return L("\(app.name) belongs to the administrator of this Mac, and this copy of Sauber has no helper tool. Drag it to the Trash in Finder, which asks for your password.") + nothing
            }
        }
        if let failure = outcome?.failures.first {
            let hint = failure.localizedCaseInsensitiveContains("permission")
                ? Localization.gap + L("Allow Sauber in System Settings, Privacy & Security, App Management, then try again.") : ""
            return L("\(app.name) could not be moved to the Trash: \(failure)") + hint
        }
        return L("\(app.name) could not be moved to the Trash.")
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
