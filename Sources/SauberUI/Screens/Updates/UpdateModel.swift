import AppKit
import Observation
import SauberCore
import SwiftUI

/// What the sidebar and the menu bar say about updates.
public enum UpdateNotice: Sendable, Equatable {
    case none
    /// The one-time question: may Sauber check GitHub daily?
    case ask
    case available(version: String)
}

/// Sauber's self-update as the app sees it: the one-time question, the daily check,
/// "Check Now", and the install with its four checks.
@Observable
public final class UpdateModel {
    /// What the model is busy with.
    public enum Activity: Sendable, Equatable {
        case idle
        /// Asking GitHub because the user pressed Check Now.
        case checking
        /// An install was asked for while a scan or a clean runs: it starts when that ends.
        case waiting
        case installing
        /// The new version is in place; Sauber is about to reopen, or waits to
        /// (`waitsToReopen`).
        case installed
    }

    public let context: AppContext
    public private(set) var notice: UpdateNotice = .none
    public private(set) var activity: Activity = .idle

    /// The version this copy is.
    public private(set) var currentVersion: String
    /// The newest release Sauber knows of and when it asked.
    public private(set) var status: UpdateStatus?
    /// The user's answer to "Check GitHub daily for new versions?".
    public private(set) var dailyCheck: SauberSettings.UpdateCheck
    /// The four checks of an install, as far as it got.
    public private(set) var checks: [UpdateCheckStep: UpdateCheckState] = [:]
    public private(set) var downloadedBytes: Int64 = 0
    /// How far an install is, 0 to 1.
    public private(set) var progress: Double = 0
    /// The new version is in place, but a scan or a clean started meanwhile: Sauber
    /// reopens when that ends, so quitting never cuts a clean short.
    public private(set) var waitsToReopen = false
    /// What went wrong with the last check or install, in a sentence.
    public private(set) var problem: String?
    /// GitHub wants a token before it shows the releases.
    public private(set) var needsToken = false
    /// Why this copy cannot install updates, or nil when it can.
    public private(set) var blocker: InstallBlocker?
    /// The update that put this version here, on the first launch after it.
    public private(set) var justUpdated: InstalledUpdate?
    /// After an update: whether the helper tool runs this version too. Nil when there is
    /// no helper to speak of.
    public private(set) var helperCarriedOver: Bool?
    /// The line under the checks after an update, when the model itself knows it (the demo).
    public private(set) var afterUpdateNote: String?

    /// Whether Sauber is scanning, cleaning or changing something. The app sets it; an
    /// install waits while it is true.
    @ObservationIgnored public var isBusy: () -> Bool = { false }
    /// Called right before the new version is opened, so the app can note where it was.
    @ObservationIgnored public var beforeReopen: () -> Void = {}
    /// Quits the app after an install. The app may replace it.
    @ObservationIgnored public var quit: () -> Void = { NSApplication.shared.terminate(nil) }
    /// The app's settings. When set, the answer to the daily-check question is saved
    /// through it, so the Settings window and the settings file agree.
    @ObservationIgnored public var settings: SettingsModel? {
        didSet {
            // An answer given before the settings were handed over went straight to the
            // settings file. Give it to the settings now, or their next save would undo it.
            guard let settings, let answer = unsavedAnswer else { return }
            unsavedAnswer = nil
            settings.value.updateCheck = answer
        }
    }

    @ObservationIgnored private let updater: Updater
    @ObservationIgnored private var started = false
    @ObservationIgnored private var unsavedAnswer: SauberSettings.UpdateCheck?
    @ObservationIgnored private var waitTask: Task<Void, Never>?
    @ObservationIgnored private var installTask: Task<Void, Never>?
    @ObservationIgnored private var reopenTask: Task<Void, Never>?
    /// The user chose "Install now" over waiting for the scan or the clean.
    @ObservationIgnored private var ignoresBusy = false
    @ObservationIgnored private var dailyTask: Task<Void, Never>?

    public init(context: AppContext) {
        let updater = Updater(context: context)
        self.context = context
        self.updater = updater
        self.currentVersion = updater.parts.currentVersion
        self.dailyCheck = context.settings.value.updateCheck
    }

    // MARK: - What the pane reads

    public var release: Release? { status?.release }
    public var lastChecked: Date? { status?.checkedAt }
    /// Whether the newest release is newer than this copy.
    public var isNewer: Bool { status?.isNewer ?? false }
    /// An install is waiting, running, or about to open the new version. If the app ended
    /// now, there would be no update, or nothing would open again after it.
    public var needsTheApp: Bool { activity == .waiting || activity == .installing || waitsToReopen }
    public var passedChecks: Int { checks.values.filter { $0 == .passed }.count }

    public func state(of step: UpdateCheckStep) -> UpdateCheckState {
        checks[step] ?? .waiting
    }

    // MARK: - Start-up

    /// Called once at start-up: clears away what an interrupted update left, says "updated"
    /// if this is the first launch after one, then asks the question or runs the daily
    /// check.
    ///
    /// - Parameter helper: What came of bringing the helper tool to this version, which the
    ///   app does before this.
    public func start(helper: HelperRefresh.Outcome = .current) async {
        guard !context.isDemo, !started else { return }
        started = true
        let updater = self.updater
        let found = await Self.lookAround(updater)
        blocker = found.blocker
        status = found.status

        if let done = found.done {
            justUpdated = done
            for step in UpdateCheckStep.allCases { checks[step] = .passed }
            if !done.leftBehind.isEmpty {
                problem = L("The update could not clear away: \(done.leftBehind.joined(separator: ", "))")
            }
            await noteHelper(helper)
        }
        syncSettings()
        if dailyCheck == .on { await runDailyCheck() }
        refreshNotice()

        // Sauber stays open in the menu bar for days: look again every hour whether a day
        // has passed since the last check.
        dailyTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
                guard let self else { return }
                if self.dailyCheck == .on, self.activity == .idle { await self.runDailyCheck() }
            }
        }
    }

    /// What start-up reads from the disk (work folders, the code signature, the state
    /// files): off the main actor.
    @concurrent nonisolated private static func lookAround(
        _ updater: Updater
    ) async -> (blocker: InstallBlocker?, status: UpdateStatus?, done: InstalledUpdate?) {
        await updater.cleanUpLeftovers()
        return (updater.installBlocker(), updater.cachedStatus(), updater.takeUnseenUpdate())
    }

    /// The Keychain may ask the user something before it answers: off the main actor.
    @concurrent nonisolated private static func store(_ token: String, _ updater: Updater) async throws {
        try updater.storeToken(token)
    }

    /// Takes the daily-check setting from the settings again, in case it changed elsewhere.
    public func syncSettings() {
        guard !context.isDemo else { return }
        dailyCheck = settings?.value.updateCheck ?? context.settings.value.updateCheck
        refreshNotice()
    }

    // MARK: - The question and the daily check

    /// The answer to "Check GitHub daily for new versions?".
    public func answer(_ allow: Bool) {
        setDailyCheck(allow)
    }

    /// Turns the daily check on or off and saves the choice. Turning it on checks now.
    public func setDailyCheck(_ on: Bool) {
        let value: SauberSettings.UpdateCheck = on ? .on : .off
        dailyCheck = value
        if let settings {
            settings.value.updateCheck = value
        } else {
            context.settings.update { $0.updateCheck = value }
            unsavedAnswer = value
        }
        refreshNotice()
        guard on, !context.isDemo else { return }
        Task { await runDailyCheck() }
    }

    /// The check Sauber makes by itself. It never shows an error: offline is normal. A
    /// missing token is remembered, so Settings can offer to store one.
    private func runDailyCheck() async {
        guard activity == .idle else { return }
        let result = await updater.dailyCheck()
        guard activity == .idle else { return }
        if let found = result.status { take(found) }
        if let problem = result.problem {
            needsToken = problem.wantsToken
        } else if result.fetched {
            needsToken = false
        }
        refreshNotice()
    }

    /// "Check Now": always asks GitHub, and says so when it cannot.
    public func checkNow() async {
        guard activity == .idle else { return }
        if context.isDemo {
            status?.checkedAt = Date()
            return
        }
        activity = .checking
        problem = nil
        do {
            take(try await updater.checkNow())
            needsToken = false
            if justUpdated == nil { checks = [:] }
        } catch {
            show(error)
        }
        activity = .idle
        refreshNotice()
    }

    /// Takes a check's answer. Once there is a newer release, the pane is about that one
    /// and no longer about the update that put this version here.
    private func take(_ found: UpdateStatus) {
        status = found
        guard found.isNewer, justUpdated != nil else { return }
        justUpdated = nil
        checks = [:]
    }

    private func refreshNotice() {
        if dailyCheck == .unanswered {
            notice = .ask
        } else if let status, status.isNewer {
            notice = .available(version: status.release.version)
        } else {
            notice = .none
        }
    }

    private func show(_ error: any Error) {
        problem = UpdateError.text(error)
        if let known = error as? UpdateError {
            // Being offline says nothing about the token; any other answer does.
            if case .offline = known {} else { needsToken = known.wantsToken }
            if case .blocked(let why) = known { blocker = why }
        }
    }

    // MARK: - The token

    /// Stores the GitHub token the user pasted in the Keychain and checks again with it.
    public func saveToken(_ text: String) async {
        do {
            try await Self.store(text, updater)
        } catch {
            problem = UpdateError.text(error)
            return
        }
        // The row stays until GitHub has answered with the new token.
        await checkNow()
    }

    // MARK: - Install

    /// "Install and Restart". If Sauber is busy with something, the install waits for it.
    public func install() {
        guard activity == .idle, isNewer else { return }
        if context.isDemo {
            playDemoInstall()
            return
        }
        guard blocker == nil else { return }
        problem = nil
        ignoresBusy = false
        guard isBusy() else {
            beginInstall()
            return
        }
        activity = .waiting
        waitTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, self.activity == .waiting else { return }
                if !self.isBusy() {
                    self.beginInstall()
                    return
                }
            }
        }
    }

    /// "Install now": does not wait for the scan or the clean to finish.
    public func installNow() {
        guard activity == .waiting else { return }
        waitTask?.cancel()
        ignoresBusy = true
        beginInstall()
    }

    /// Takes back an install that is still waiting.
    public func cancelWaiting() {
        guard activity == .waiting else { return }
        waitTask?.cancel()
        activity = .idle
    }

    private func beginInstall() {
        activity = .installing
        checks = [:]
        downloadedBytes = 0
        progress = 0.03
        problem = nil
        justUpdated = nil
        let updater = self.updater
        installTask = Task { [weak self] in
            let (events, feed) = AsyncStream.makeStream(of: UpdateEvent.self)
            let work = Task { [weak self] () -> Result<InstalledUpdate, any Error> in
                defer { feed.finish() }
                do {
                    // The newest release as of now, not as of the last check.
                    let latest = try await updater.checkNow()
                    self?.status = latest
                    return .success(try await updater.install(latest.release) { feed.yield($0) })
                } catch {
                    return .failure(error)
                }
            }
            for await event in events { self?.apply(event) }
            self?.finishInstall(await work.value)
        }
    }

    private func apply(_ event: UpdateEvent) {
        switch event {
        case .check(let step, let state):
            checks[step] = state
            let base: Double = switch step {
            case .releaseSignature: 0.06
            case .checksum: 0.52
            case .developer: 0.68
            case .notarization: 0.80
            }
            if state == .running { progress = max(progress, base) }
            if state == .passed { progress = max(progress, base + (step == .notarization ? 0.10 : 0.06)) }
        case .downloaded(let bytes, let total):
            downloadedBytes = bytes
            if total > 0 { progress = max(progress, 0.12 + 0.38 * min(Double(bytes) / Double(total), 1)) }
        case .stage(let stage):
            let reached: Double = switch stage {
            case .fetchingList: 0.04
            case .downloading: 0.12
            case .openingImage: 0.60
            case .copying: 0.63
            case .replacing: 0.94
            case .cleaningUp: 0.97
            }
            progress = max(progress, reached)
        }
    }

    private func finishInstall(_ result: Result<InstalledUpdate, any Error>) {
        switch result {
        case .success(let done):
            progress = 1
            activity = .installed
            guard !ignoresBusy, isBusy() else {
                reopen(as: done.to)
                return
            }
            waitsToReopen = true
            reopenTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let self, self.waitsToReopen else { return }
                    if !self.isBusy() {
                        self.reopen(as: done.to)
                        return
                    }
                }
            }
        case .failure(let error):
            activity = .idle
            progress = 0
            show(error)
            refreshNotice()
        }
    }

    /// "Reopen now": does not wait for the scan or the clean to finish.
    public func reopenNow() {
        guard waitsToReopen else { return }
        reopenTask?.cancel()
        reopen(as: release?.version ?? "")
    }

    /// Opens the new version and quits this one.
    func reopen(as version: String) {
        waitsToReopen = false
        beforeReopen()
        do {
            try updater.relaunch()
        } catch {
            problem = L("Sauber \(version) is installed. Quit and reopen Sauber to use it.")
            return
        }
        let quit = self.quit
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            quit()
        }
    }

    /// Opens Sauber again as it is and quits this copy: what macOS wants after Full Disk
    /// Access is switched on. False when Sauber does not run from an app it can open.
    @discardableResult
    public func reopenAsIs() -> Bool {
        do {
            try updater.relaunch()
        } catch {
            return false
        }
        let quit = self.quit
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            quit()
        }
        return true
    }

    // MARK: - After an update

    /// The helper tool is part of the app, and is registered again after an update so macOS
    /// starts the new one. This notes whether that worked, for the line under the checks.
    private func noteHelper(_ outcome: HelperRefresh.Outcome) async {
        switch outcome {
        case .refreshed: helperCarriedOver = true
        case .failed: helperCarriedOver = false
        case .current:
            // Either it runs this version already, or there is none, or it does not answer.
            guard await context.helper.status() == .installed else { return }
            helperCarriedOver = await context.helper.version() == currentVersion
        }
    }

    // MARK: - The release page

    /// The release's page on GitHub, for "Full release notes". Only ever a GitHub address.
    public var releasePage: URL {
        let fallback = URL(string: "https://github.com/\(AppInfo.repository)/releases")!
        guard let text = release?.pageURL, let url = URL(string: text), url.scheme == "https", url.host == "github.com" else {
            return fallback
        }
        return url
    }

    public func openReleasePage() {
        guard !context.isDemo else { return }
        NSWorkspace.shared.open(releasePage)
    }

    // MARK: - Demo

    /// The states the pictures show, and after them the rarer ones: an
    /// install that waits for a scan, a check that failed, a repository that wants a
    /// token, and a copy that cannot install updates.
    public enum DemoState: Sendable {
        case question, available, installing, updated
        case waiting, waitingToReopen, failed, needsToken, cannotInstall
    }

    public func loadDemo(_ state: DemoState = .available) {
        let now = Date()
        func today(_ hour: Int, _ minute: Int) -> Date {
            Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: now) ?? now
        }
        let release = Release.demo(now: now)
        activity = .idle
        checks = [:]
        downloadedBytes = 0
        progress = 0
        waitsToReopen = false
        problem = nil
        needsToken = false
        blocker = nil
        justUpdated = nil
        helperCarriedOver = nil
        afterUpdateNote = nil
        currentVersion = "1.4.2"
        dailyCheck = .on

        switch state {
        case .question:
            dailyCheck = .unanswered
            status = nil
        case .available:
            status = UpdateStatus(release: release, checkedAt: today(9, 41), current: currentVersion)
        case .installing:
            status = UpdateStatus(release: release, checkedAt: today(9, 41), current: currentVersion)
            activity = .installing
            checks = [.releaseSignature: .passed, .checksum: .passed, .developer: .passed, .notarization: .running]
            downloadedBytes = 18_000_000
            progress = 0.8
        case .waiting:
            status = UpdateStatus(release: release, checkedAt: today(9, 41), current: currentVersion)
            activity = .waiting
        case .waitingToReopen:
            status = UpdateStatus(release: release, checkedAt: today(9, 41), current: currentVersion)
            activity = .installed
            waitsToReopen = true
            for step in UpdateCheckStep.allCases { checks[step] = .passed }
            downloadedBytes = 18_000_000
            progress = 1
        case .failed:
            status = UpdateStatus(release: release, checkedAt: today(9, 41), current: currentVersion)
            let why = UpdateError.checksumMismatch(UpdateAssets.diskImage(version: release.version)).description
            checks = [.releaseSignature: .passed, .checksum: .failed(why)]
            problem = why
        case .needsToken:
            status = nil
            needsToken = true
            problem = UpdateError.needsToken.description
        case .cannotInstall:
            status = UpdateStatus(release: release, checkedAt: today(9, 41), current: currentVersion)
            blocker = .noReleaseKey
        case .updated:
            currentVersion = "1.5.0"
            status = UpdateStatus(release: release, checkedAt: today(9, 44), current: currentVersion)
            justUpdated = InstalledUpdate(from: "1.4.2", to: "1.5.0", date: today(9, 44), seen: true)
            for step in UpdateCheckStep.allCases { checks[step] = .passed }
            afterUpdateNote = L("Full Disk Access and the helper tool carried over to this version.")
        }
        refreshNotice()
    }

    /// In the demo an install only walks through these states.
    private func playDemoInstall() {
        loadDemo(.installing)
        installTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard let self, self.activity == .installing else { return }
            self.loadDemo(.updated)
        }
    }
}
