import Foundation
import Observation
import SauberCore

/// The settings that take more than writing down a value: the login item and the weekly scan
/// go to macOS first, and lists of paths are checked. The panes of Settings and agents both
/// change them here.
@Observable
public final class SettingsActions {
    /// Sauber among the user's login items. Tests and sample data have a stand-in.
    struct LoginItems: Sendable {
        var isEnabled: @Sendable () -> Bool
        var setEnabled: @Sendable (Bool) throws -> Void

        static let real = LoginItems(isEnabled: { LoginItem.isEnabled }, setEnabled: { try LoginItem.setEnabled($0) })
        static let none = LoginItems(isEnabled: { false }, setEnabled: { _ in throw ScheduleError.notInAppBundle })
    }

    private let context: AppContext
    private let settings: SettingsModel
    @ObservationIgnored private let loginItems: LoginItems
    /// Asks for permission to post notifications when a change needs it.
    @ObservationIgnored var settingsChanged: (_ old: SauberSettings, _ new: SauberSettings) -> Void = { _, _ in }
    /// Developer follows its scope at once, without a new scan.
    @ObservationIgnored var scopeChanged: (SauberSettings.DeveloperScope) -> Void = { _ in }

    init(context: AppContext, settings: SettingsModel, loginItems: LoginItems? = nil) {
        self.context = context
        self.settings = settings
        self.loginItems = loginItems ?? (context.env.isRealRoot && !context.isDemo ? .real : .none)
        exclusionsAreLost = context.settings.lostExclusions
    }

    // MARK: - Open at login

    /// Why "Open Sauber at login" could not be changed.
    public private(set) var loginProblem = ""
    /// What the switch shows while macOS is asked to change the login item.
    public private(set) var pendingLogin: Bool?
    public var opensAtLogin: Bool { pendingLogin ?? settings.value.openAtLogin }

    /// Changes the login item first and the setting only if macOS agreed. Returns why it was
    /// not changed, or nil.
    @discardableResult
    public func setOpensAtLogin(_ on: Bool) async -> String? {
        if context.isDemo {
            settings.value.openAtLogin = on
            return nil
        }
        guard pendingLogin == nil else { return L("Another change to the login item is under way.") }
        pendingLogin = on
        let items = loginItems
        // Off the main actor, since macOS answers from another process.
        let (registered, failure) = await Task.detached(priority: .userInitiated) { () -> (Bool, (any Error)?) in
            do {
                try items.setEnabled(on)
                return (items.isEnabled(), nil)
            } catch {
                return (items.isEnabled(), error)
            }
        }.value
        settings.value.openAtLogin = registered
        pendingLogin = nil
        if let failure {
            loginProblem = "\(on ? L("Sauber could not be added to the login items.") : L("Sauber could not be taken off the login items.")) \(AccessModel.words(failure))"
        } else if on, !registered {
            loginProblem = L("macOS has not turned this on yet. Allow Sauber in System Settings, General, Login Items & Extensions.")
        } else {
            loginProblem = ""
        }
        return loginProblem.isEmpty ? nil : loginProblem
    }

    /// macOS has the last word on login items: the setting follows what is registered.
    func syncLoginItem() async {
        guard !context.isDemo else { return }
        let items = loginItems
        let registered = await Task.detached(priority: .userInitiated) { items.isEnabled() }.value
        guard pendingLogin == nil else { return }
        if settings.value.openAtLogin != registered { settings.value.openAtLogin = registered }
        if registered { loginProblem = "" }
    }

    // MARK: - The weekly scan and the warning

    /// Why the last change to the schedule was not taken.
    public private(set) var scheduleProblem = ""
    /// The weekly scan is switched on, but macOS does not have it scheduled.
    public private(set) var scheduleIsMissing = false
    /// The schedule as the controls show it while a change is on its way to macOS.
    private var pendingSchedule: SauberSettings?
    /// The change being handed to macOS. The next one waits for it, so they arrive in order.
    @ObservationIgnored private var scheduling: Task<String?, Never>?

    /// The settings with the change that is on its way, for the controls.
    public var schedule: SauberSettings { pendingSchedule ?? settings.value }

    /// Hands a change of the schedule to macOS and saves it if that worked. If it did not,
    /// the settings stay as they were. Returns why, or nil.
    @discardableResult
    public func changeSchedule(_ change: (inout SauberSettings) -> Void) async -> String? {
        // A change builds on the one still on its way, so neither is lost.
        var next = schedule
        change(&next)
        return await apply(next)
    }

    /// Hands the schedule to macOS once more, as it is.
    public func scheduleAgain() async {
        _ = await apply(settings.value)
    }

    private func apply(_ next: SauberSettings) async -> String? {
        if context.isDemo {
            settings.value = next
            return nil
        }
        pendingSchedule = next
        let earlier = scheduling
        let installer = MaintenanceScanner(context: context).schedule
        let work = Task { () -> String? in
            _ = await earlier?.value
            let failure = await Task.detached(priority: .userInitiated) { () -> (any Error)? in
                do {
                    try installer.apply(next)
                    return nil
                } catch {
                    return error
                }
            }.value
            if let failure {
                scheduleProblem = "\(L("The schedule was not changed.")) \(AccessModel.words(failure))"
            } else {
                saveSchedule(next)
                scheduleProblem = ""
            }
            // A later change is still waiting if the controls have moved on from this one.
            if pendingSchedule == next { pendingSchedule = nil }
            await checkSchedule()
            return failure == nil ? nil : scheduleProblem
        }
        scheduling = work
        return await work.value
    }

    /// Saves the schedule's own settings. Anything else that changed while macOS was busy
    /// (in another window) is left as it is now.
    private func saveSchedule(_ next: SauberSettings) {
        let old = settings.value
        var value = old
        value.weeklyScan = next.weeklyScan
        value.scheduleWeekday = next.scheduleWeekday
        value.scheduleHour = next.scheduleHour
        value.afterScheduledScan = next.afterScheduledScan
        value.warnWhenSpaceIsLow = next.warnWhenSpaceIsLow
        value.lowSpaceBytes = next.lowSpaceBytes
        settings.value = value
        settingsChanged(old, value)
    }

    /// Compares what the settings say with what macOS has.
    func checkSchedule() async {
        guard !context.isDemo else { return }
        guard settings.value.weeklyScan else {
            scheduleIsMissing = false
            return
        }
        let installer = MaintenanceScanner(context: context).schedule
        let scheduled = await Task.detached(priority: .userInitiated) { installer.isInstalled }.value
        scheduleIsMissing = settings.value.weeklyScan && !scheduled
    }

    // MARK: - Exclusions and project folders

    /// The stored exclusions could not be read, and nobody has said yet that this list is right.
    public private(set) var exclusionsAreLost: Bool

    /// Adds paths every scan skips. Returns what was left out or stored differently, and why.
    public func exclude(_ paths: [URL]) -> [String] {
        let change = SettingsPaths.adding(paths, to: settings.value.exclusions, purpose: .exclusions, env: context.env)
        settings.value.exclusions = change.paths
        exclusionsAreLost = context.settings.lostExclusions
        return change.notes
    }

    public func removeExclusion(_ path: String) {
        settings.value.exclusions = SettingsPaths.removing(path, from: settings.value.exclusions)
        exclusionsAreLost = context.settings.lostExclusions
    }

    /// The list is right as it is.
    public func confirmExclusions() {
        context.settings.confirmExclusions()
        exclusionsAreLost = false
    }

    public func addProjectFolders(_ folders: [URL]) -> [String] {
        let change = SettingsPaths.adding(folders, to: settings.value.projectFolders, purpose: .projectFolders, env: context.env)
        settings.value.projectFolders = change.paths
        return change.notes
    }

    public func removeProjectFolder(_ path: String) {
        settings.value.projectFolders = SettingsPaths.removing(path, from: settings.value.projectFolders)
    }

    /// The folders the deep scan reads, each once, as the settings write paths.
    public func setDeepScanFolders(_ folders: [URL]) {
        var seen = Set<String>()
        settings.value.deepScanFolders = folders.map(context.env.display).filter { seen.insert($0).inserted }
    }

    /// What Developer selects on its own.
    public func setDeveloperScope(_ scope: SauberSettings.DeveloperScope) {
        settings.value.developerScope = scope
        scopeChanged(scope)
    }
}
