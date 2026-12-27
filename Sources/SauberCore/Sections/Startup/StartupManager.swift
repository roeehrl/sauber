import Foundation

/// Turns startup items off and on, and removes the ones that may be removed.
///
/// What it will do is deliberately narrow:
/// - launch agents are turned off and on with `launchctl disable|enable gui/<uid>/<label>`,
///   and stopped or started with `bootout` / `bootstrap`;
/// - system daemons go through the root helper;
/// - login items and items bundled in apps can only be changed by the user, so the answer
///   is "open System Settings";
/// - only launch agents in ~/Library/LaunchAgents are removed, after they are stopped, and
///   their file goes to the Trash through the clean engine;
/// - Apple's items and Sauber's own are never touched.
public struct StartupManager: Sendable {
    public let context: AppContext
    let system: StartupSystem

    public init(context: AppContext) {
        self.init(context: context, system: .live(context.env))
    }

    /// With a stand-in for launchd, for tests.
    public init(context: AppContext, system: StartupSystem) {
        self.context = context
        self.system = system
    }

    public enum Outcome: Sendable, Equatable {
        /// Done. `note` says anything the user should know ("still running until you log out").
        case changed(isOn: Bool, note: String?)
        /// The item's file is in the Trash.
        case removed
        /// Only the user can do this, in System Settings, Login Items. The text says what to
        /// look for there.
        case needsSystemSettings(String)
        /// Sauber never does this, and why.
        case refused(String)
        /// It was tried and did not work. Nothing was left half done unless the text says so.
        case failed(String)
    }

    /// System Settings, Login Items.
    public static let loginItemsSettings = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"

    private static let labelCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-@+")

    /// A label that is safe to put into a launchd target such as "gui/501/<label>": plain
    /// letters, digits and ". _ - @ +". A slash would change what the target means.
    public static func isPlainLabel(_ label: String) -> Bool {
        guard !label.isEmpty, label.count <= 255, !label.hasPrefix("-"), label != ".", label != ".." else { return false }
        return label.allSatisfy { labelCharacters.contains($0) }
    }

    /// Apple's items and Sauber's own. Worked out again here from the label and the
    /// signature, so the answer does not rest on what a caller put into `control`.
    public static func isProtected(_ item: StartupItem) -> Bool {
        isSaubers(item) || (item.label.hasPrefix("com.apple.")
            && ((item.signing == .apple && !item.runsCommand) || item.signing == .unknown || item.signing == .missing))
    }

    static func isSaubers(_ item: StartupItem) -> Bool {
        item.label == AppInfo.bundleID || item.label == AppInfo.helperLabel || item.label == AppInfo.scheduleLabel
            || item.label.hasPrefix(AppInfo.bundleID + ".")
    }

    // MARK: - On and off

    public func setEnabled(_ item: StartupItem, _ on: Bool) async -> Outcome {
        if context.isDemo { return .changed(isOn: on, note: nil) }
        if Self.isProtected(item) || item.control == .locked {
            return .refused(Self.isSaubers(item)
                ? L("This belongs to Sauber. Change it in Sauber's settings.")
                : L("Sauber leaves Apple's items alone."))
        }
        switch item.control {
        case .locked:
            return .refused(L("Sauber leaves this item alone."))

        case .systemSettings:
            return .needsSystemSettings(
                L("macOS lets only you change this one. System Settings is open at Login Items: look for \(item.name)."))

        case .helper:
            guard item.kind == .launchDaemon, Self.isPlainLabel(item.label) else {
                return .refused(L("Sauber does not hand this label to the helper tool."))
            }
            guard !isDefinedByMacOS(item) else { return .refused(Self.sharesLabel(item)) }
            do {
                let reply = try await context.helper.run(.setSystemDaemon(label: item.label, enabled: on))
                guard reply.ok else {
                    return .failed(reply.output.isEmpty ? L("The helper tool could not change \(item.name).") : reply.output)
                }
            } catch {
                return .failed(L("A system daemon can only be changed by the helper tool.") + " \(error)")
            }
            await record(item, on: on)
            return .changed(isOn: on, note: nil)

        case .launchctl:
            guard item.kind == .launchAgent, Self.isPlainLabel(item.label), let path = item.path else {
                return .refused(L("Sauber does not hand this label to launchctl."))
            }
            guard isStillTheSame(item) else {
                return .failed(L("\(item.name) has changed since the scan. Scan again."))
            }
            // launchd goes by the label alone. If macOS or another file has a job of the same
            // label, these commands would hit that one.
            guard !isDefinedByMacOS(item) else { return .refused(Self.sharesLabel(item)) }
            let target = "\(system.guiDomain)/\(item.label)"
            let before = await loaded(item, URL(fileURLWithPath: path))
            switch before {
            case .noAnswer: return .failed(L("launchctl could not be started, so nothing was changed."))
            case .unclear: return .failed(L("launchd did not say whether \(item.name) is running, so nothing was changed."))
            case .otherJob: return .refused(Self.sharesLabel(item))
            case .no, .yes: break
            }
            guard let first = await system.launchctl([on ? "enable" : "disable", target]) else {
                return .failed(L("launchctl could not be started, so nothing was changed."))
            }
            guard first.ok else {
                let why = Self.reason(first)
                return .failed(on ? L("launchd would not turn \(item.name) on: \(why)") : L("launchd would not turn \(item.name) off: \(why)"))
            }
            // The record is changed. Now match what is running to it. The result that counts
            // is whether the job is loaded afterwards.
            await record(item, on: on)
            if on {
                if before == .no { _ = await system.launchctl(["bootstrap", system.guiDomain, path]) }
                let after = await system.launchctl(["print", target])?.ok
                return .changed(isOn: true, note: after == false ? L("\(item.name) is allowed again and starts at the next login.") : nil)
            }
            guard before == .yes else { return .changed(isOn: false, note: nil) }
            _ = await system.launchctl(["bootout", target])
            return .changed(isOn: false, note: await hasStopped(target)
                ? nil : L("\(item.name) is off from the next login. It is still running now."))
        }
    }

    // MARK: - Remove

    /// Whether `remove` would be attempted at all. The same checks run again inside it.
    public func canRemove(_ item: StartupItem) -> Bool {
        removableFile(item) != nil
    }

    /// Stops a launch agent and moves its property list to the Trash. The program or script
    /// it ran is left where it is.
    public func remove(_ item: StartupItem) async -> Outcome {
        if context.isDemo { return .removed }
        if Self.isProtected(item) {
            return .refused(Self.isSaubers(item) ? L("This belongs to Sauber.") : L("Sauber leaves Apple's items alone."))
        }
        guard let file = removableFile(item) else {
            return .refused(L("Sauber only removes launch agents in ~/Library/LaunchAgents."))
        }
        guard FSScan.exists(file), isStillTheSame(item) else {
            return .failed(L("\(item.name) has changed since the scan. Scan again."))
        }

        let request = CleanRequest(
            id: item.id, section: .startup, title: L("Remove \(item.name)"), paths: [file], method: .trash)
        // Ask the engine first, so a job is not stopped for a file that may not be removed.
        if let why = Self.problem(await context.engine.run([request], dryRun: true)) {
            return .failed(L("\(item.name) was left in place: \(why)"))
        }

        // Stop it: a file that is removed while its job is loaded keeps running until the next
        // login. Only a job that was loaded from this very file is stopped. If that cannot be
        // checked, nothing is removed.
        let target = "\(system.guiDomain)/\(item.label)"
        let before = await loaded(item, file)
        switch before {
        case .noAnswer: return .failed(L("launchctl could not be started, so \(item.name) was left in place."))
        case .unclear: return .failed(L("launchd did not say whether \(item.name) is running, so it was left in place."))
        case .no, .otherJob: break
        case .yes:
            _ = await system.launchctl(["bootout", target])
            guard await hasStopped(target) else {
                return .failed(L("\(item.name) could not be stopped, so it was left in place."))
            }
        }

        if let why = Self.problem(await context.engine.run([request], logTitle: L("Remove startup item"))) {
            // Put things back as they were: the file is still there, so the job should be too.
            if before == .yes { _ = await system.launchctl(["bootstrap", system.guiDomain, file.path]) }
            return .failed(L("\(item.name) could not be moved to the Trash: \(why)"))
        }
        return .removed
    }

    /// Why the engine did not do the one thing it was asked, or nil if it did.
    private static func problem(_ summary: CleanSummary) -> String? {
        guard let outcome = summary.outcomes.first else { return L("nothing was moved") }
        if let why = outcome.failures.first ?? outcome.skipped { return why }
        return outcome.removedItems > 0 ? nil : L("nothing was moved")
    }

    // MARK: - What launchd has under this label

    private enum Loaded {
        /// Not loaded.
        case no
        /// Loaded from the item's own file.
        case yes
        /// A job with the same label is loaded from somewhere else.
        case otherJob
        /// launchctl could not be started.
        case noAnswer
        /// It answered with something other than the job or "no such job".
        case unclear
    }

    private func loaded(_ item: StartupItem, _ file: URL) async -> Loaded {
        guard let out = await system.launchctl(["print", "\(system.guiDomain)/\(item.label)"]) else { return .noAnswer }
        // 113: "Could not find service".
        guard out.ok else { return out.status == 113 ? .no : .unclear }
        guard let path = LaunchctlOutput.service(out.text).plistPath else { return .otherJob }
        func real(_ url: URL) -> String { url.resolvingSymlinksInPath().path }
        return real(URL(fileURLWithPath: path)) == real(file) ? .yes : .otherJob
    }

    /// `bootout` can return before the job is gone, so look a few times (five seconds in all).
    private func hasStopped(_ target: String) async -> Bool {
        for look in 0..<20 {
            if look > 0 { try? await Task.sleep(for: system.settle) }
            guard let out = await system.launchctl(["print", target]) else { return false }
            if out.status == 113 { return true }
        }
        return false
    }

    /// macOS itself has a job with this label. An item may borrow the label of one, and
    /// launchd would then turn the real one off.
    private func isDefinedByMacOS(_ item: StartupItem) -> Bool {
        let folder = context.env.expand(item.kind == .launchDaemon ? "/System/Library/LaunchDaemons" : "/System/Library/LaunchAgents")
        if FSScan.exists(folder.appendingPathComponent(item.label + ".plist")) { return true }
        return FSScan.children(folder).contains { file in
            guard file.pathExtension == "plist", case .job(let job) = LaunchdJob.read(file) else { return false }
            return job.label == item.label
        }
    }

    private static func sharesLabel(_ item: StartupItem) -> String {
        L("\(item.name) uses the same label as another job, so turning it off or on would change that one too.") + Localization.gap
            + (item.canRemove ? L("Its file can still be removed.") : L("Sauber leaves it alone."))
    }

    // MARK: - Checks

    /// The property list of an item that may be removed: a launch agent whose file sits
    /// directly in ~/Library/LaunchAgents. Nil for everything else.
    private func removableFile(_ item: StartupItem) -> URL? {
        guard item.kind == .launchAgent, item.source == .userAgents, !Self.isProtected(item),
              Self.isPlainLabel(item.label), let path = item.path, path.hasPrefix("/")
        else { return nil }
        let file = URL(fileURLWithPath: path).standardizedFileURL
        let folder = context.env.expand("~/Library/LaunchAgents").standardizedFileURL
        guard file.pathExtension == "plist", file.deletingLastPathComponent().path == folder.path else { return nil }
        return file
    }

    /// The file on the disk still defines the job that was scanned.
    private func isStillTheSame(_ item: StartupItem) -> Bool {
        guard let path = item.path else { return false }
        guard case .job(let job) = LaunchdJob.read(URL(fileURLWithPath: path)) else { return false }
        return job.label == item.label
    }

    private static func reason(_ out: ProcessOutput) -> String {
        let said = out.errorText.trimmingCharacters(in: .whitespacesAndNewlines)
        return said.isEmpty ? L("status \(Int(out.status))") : String(said.prefix(200))
    }

    private func record(_ item: StartupItem, on: Bool) async {
        await context.log.record(ActivityEntry(
            date: context.env.now(), kind: .startup, title: on ? L("Turn on \(item.name)") : L("Turn off \(item.name)"),
            result: "\(item.kind.title) \(item.label)",
            details: [ActivityDetail(path: item.displayPath, bytes: 0)]))
    }
}
