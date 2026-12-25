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
            && ((item.signing == .apple && !item.runsCommand) || item.signing == .unknown))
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
                ? "This belongs to Sauber. Change it in Sauber's settings."
                : "Sauber leaves Apple's items alone.")
        }
        switch item.control {
        case .locked:
            return .refused("Sauber leaves this item alone.")

        case .systemSettings:
            return .needsSystemSettings(
                "macOS lets only you change this one. System Settings is open at Login Items: look for \(item.name).")

        case .helper:
            guard item.kind == .launchDaemon, Self.isPlainLabel(item.label) else {
                return .refused("Sauber does not hand this label to the helper tool.")
            }
            do {
                let reply = try await context.helper.run(.setSystemDaemon(label: item.label, enabled: on))
                guard reply.ok else {
                    return .failed(reply.output.isEmpty ? "The helper tool could not change \(item.name)." : reply.output)
                }
            } catch {
                return .failed("A system daemon can only be changed by the helper tool. \(error)")
            }
            await record(item, on: on)
            return .changed(isOn: on, note: nil)

        case .launchctl:
            guard item.kind == .launchAgent, Self.isPlainLabel(item.label), let path = item.path else {
                return .refused("Sauber does not hand this label to launchctl.")
            }
            guard isStillTheSame(item) else {
                return .failed("\(item.name) has changed since the scan. Scan again.")
            }
            let target = "\(system.guiDomain)/\(item.label)"
            guard let first = await system.launchctl([on ? "enable" : "disable", target]) else {
                return .failed("launchctl could not be started, so nothing was changed.")
            }
            guard first.ok else {
                return .failed("launchd would not turn \(item.name) \(on ? "on" : "off"): \(Self.reason(first))")
            }
            // The record is changed. Now match what is running to it. launchd answers with
            // an error when the job is already in the state asked for, so the result that
            // counts is whether the job is loaded afterwards.
            if on {
                _ = await system.launchctl(["bootstrap", system.guiDomain, path])
            } else {
                _ = await system.launchctl(["bootout", target])
            }
            let loaded = await system.launchctl(["print", target])?.ok
            await record(item, on: on)
            if on {
                return .changed(isOn: true, note: loaded == false ? "\(item.name) is allowed again and starts at the next login." : nil)
            }
            return .changed(isOn: false, note: loaded == true ? "\(item.name) is off from the next login. It is still running now." : nil)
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
            return .refused(Self.isSaubers(item) ? "This belongs to Sauber." : "Sauber leaves Apple's items alone.")
        }
        guard let file = removableFile(item) else {
            return .refused("Sauber only removes launch agents in ~/Library/LaunchAgents.")
        }
        guard FSScan.exists(file), isStillTheSame(item) else {
            return .failed("\(item.name) has changed since the scan. Scan again.")
        }

        // Stop it first: a file that is removed while its job is loaded keeps running until
        // the next login. `bootout` reports an error for a job that is not loaded, so what is
        // checked is the state afterwards. If that cannot be checked, nothing is removed.
        let target = "\(system.guiDomain)/\(item.label)"
        guard await system.launchctl(["bootout", target]) != nil,
              let check = await system.launchctl(["print", target])
        else {
            return .failed("launchctl could not be started, so \(item.name) was left in place.")
        }
        guard !check.ok else {
            return .failed("\(item.name) could not be stopped, so it was left in place.")
        }

        let request = CleanRequest(
            id: item.id, section: .startup, title: "Remove \(item.name)", paths: [file], method: .trash)
        let summary = await context.engine.run([request], logTitle: "Remove startup item")
        guard let outcome = summary.outcomes.first, outcome.failures.isEmpty, outcome.skipped == nil,
              outcome.removedItems > 0
        else {
            // Put things back as they were: the file is still there, so the job should be too.
            _ = await system.launchctl(["bootstrap", system.guiDomain, file.path])
            let why = summary.outcomes.first.flatMap { $0.failures.first ?? $0.skipped } ?? "nothing was moved"
            return .failed("\(item.name) could not be moved to the Trash: \(why)")
        }
        return .removed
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
        return said.isEmpty ? "status \(out.status)" : String(said.prefix(200))
    }

    private func record(_ item: StartupItem, on: Bool) async {
        await context.log.record(ActivityEntry(
            date: context.env.now(), kind: .startup, title: "Turn \(on ? "on" : "off") \(item.name)",
            result: "\(item.kind.title) \(item.label)",
            details: [ActivityDetail(path: item.displayPath, bytes: 0)]))
    }
}
