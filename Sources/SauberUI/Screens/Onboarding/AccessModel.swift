import AppKit
import Observation
import SauberCore
import SwiftUI

/// What macOS lets Sauber do: whether it may read the folders macOS guards (Full Disk
/// Access), and where the helper tool stands. Settings and the first-run sheet show it.
@Observable
public final class AccessModel {
    public enum State: Sendable, Equatable { case unknown, granted, missing }

    public let context: AppContext
    public private(set) var fullDiskAccess: State = .unknown
    /// Guarded folders macOS still refuses although another one opens: a grant that covers
    /// only some folders. Names as a sentence uses them: "Mail", "Messages".
    public private(set) var stillGuarded: [String] = []
    /// Where the helper tool stands, or nil before the first look.
    public private(set) var helper: HelperStatus?
    /// An install or a removal is under way.
    public private(set) var helperIsBusy = false
    /// Why the last install or removal failed, in a sentence.
    public private(set) var helperError: String?
    /// Counts installs and removals, so a look that began before one cannot undo its result.
    @ObservationIgnored private var helperChanges = 0

    public init(context: AppContext) {
        self.context = context
    }

    /// Looks again at everything. Call when the app becomes active: the user may just have
    /// come back from System Settings.
    public func refresh() {
        probe()
        guard !context.isDemo else { return }
        Task { await refreshHelper() }
    }

    /// Looks again at Full Disk Access only: opens the few guarded folders and closes them.
    /// Four `open` calls that macOS answers at once (well under a millisecond on this Mac),
    /// so it runs where it is called and the answer is there when it returns; cheap enough
    /// to repeat while the first-run sheet waits for the grant.
    public func probe() {
        let report = AccessProbe.report(context.env)
        fullDiskAccess = switch report.result {
        case .granted: .granted
        case .missing: .missing
        case .unknown: .unknown
        }
        stillGuarded = report.stillGuarded
    }

    public func loadDemo() {
        fullDiskAccess = .granted
        stillGuarded = []
        helper = .installed
        helperError = nil
    }

    // MARK: - Helper tool

    /// Asks the helper where it stands.
    public func refreshHelper() async {
        guard !context.isDemo, !helperIsBusy else { return }
        let changes = helperChanges
        let status = await context.helper.status()
        guard changes == helperChanges else { return }
        helper = status
    }

    /// Registers the helper with macOS. macOS may then ask the user to allow it.
    public func installHelper() async {
        guard !helperIsBusy else { return }
        if context.isDemo {
            helper = .installed
            return
        }
        helperIsBusy = true
        helperChanges += 1
        helperError = nil
        do {
            try await context.helper.install()
        } catch {
            helperError = "The helper tool was not installed. \(Self.words(error))"
        }
        let status = await context.helper.status()
        helper = status
        // macOS reports a helper that waits for the user's approval as a failed install. It
        // is not one, and the row already says what to do.
        if status == .installed || status == .needsApproval { helperError = nil }
        helperIsBusy = false
    }

    /// Takes the helper out again. Tasks that need it then say so.
    public func removeHelper() async {
        guard !helperIsBusy else { return }
        if context.isDemo {
            helper = .notInstalled
            return
        }
        helperIsBusy = true
        helperChanges += 1
        helperError = nil
        do {
            try await context.helper.uninstall()
        } catch {
            helperError = "The helper tool was not removed. \(Self.words(error))"
        }
        helper = await context.helper.status()
        helperIsBusy = false
    }

    // MARK: - System Settings

    /// Opens a page of System Settings. In the demo nothing outside the app is started.
    public func open(_ link: SystemSettingsLink) {
        guard !context.isDemo else { return }
        NSWorkspace.shared.open(link.url)
    }

    /// An error as a sentence that ends with a full stop.
    static func words(_ error: any Error) -> String {
        let text = (error as? HelperError)?.description ?? error.localizedDescription
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return "" }
        return ".!?".contains(last) ? trimmed : trimmed + "."
    }
}

public extension AppModel {
    /// What the app does about Full Disk Access when it opens. On the first run it shows
    /// the sheet that explains the permission; once access is there (the user granted it
    /// and reopened Sauber, as the sheet asks) the first scan starts on its own.
    func beginFirstRun() {
        access.refresh()
        guard !context.isDemo, !settings.value.hasFinishedFirstRun else { return }
        if access.fullDiskAccess == .granted {
            finishFirstRun()
        } else {
            showsOnboarding = true
        }
    }

    /// Closes the first-run sheet for good and starts the first scan.
    func finishFirstRun() {
        showsOnboarding = false
        settings.value.hasFinishedFirstRun = true
        startScan()
        if let link = heldLink {
            heldLink = nil
            open(link)
        }
    }
}
