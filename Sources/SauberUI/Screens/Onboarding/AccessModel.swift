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
    /// Why the folder that was chosen did not do, in a sentence.
    public private(set) var folderError: String?
    /// Shows the panel a folder is chosen in. Tests put their own here.
    @ObservationIgnored var pickFolder: (URL) -> URL? = { AccessModel.openPanel($0) }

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
        // In the sandbox Full Disk Access opens nothing. What counts is the home folder the
        // person chose; `fullDiskAccess` then says whether Sauber can see it.
        guard context.env.edition.has(.fullDiskAccess) || context.isDemo else {
            fullDiskAccess = context.folders.covers(context.env.home) ? .granted : .missing
            stillGuarded = []
            return
        }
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

    // MARK: - Folders, for the App Store edition

    /// Asks for the home folder in an open panel and remembers the answer. macOS lets a
    /// sandboxed app into exactly what is chosen there, so anything else does not do.
    public func chooseHomeFolder() {
        guard !context.isDemo else { return }
        let home = context.env.home
        guard let chosen = pickFolder(home) else { return }
        guard chosen.standardizedFileURL.path == home.standardizedFileURL.path
            || home.standardizedFileURL.path.hasPrefix(chosen.standardizedFileURL.path == "/" ? "/" : chosen.standardizedFileURL.path + "/")
        else {
            folderError = L("That is not your home folder. Choose \(context.env.display(home)), the folder with your name.")
            return
        }
        do {
            try context.folders.grant(chosen)
            folderError = nil
        } catch {
            folderError = L("macOS did not let Sauber into that folder. \(Self.words(error))")
        }
        probe()
    }

    private static func openPanel(_ home: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.directoryURL = home
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = L("Let Sauber In")
        panel.message = L("Your home folder is already selected. Click Let Sauber In.")
        return panel.runModal() == .OK ? panel.url : nil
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
            helperError = L("The helper tool was not installed. \(Self.words(error))")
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
            helperError = L("The helper tool was not removed. \(Self.words(error))")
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
        guard !context.isDemo else { return }
        // The App Store edition can do nothing without its folder, so it asks again whenever
        // the folder is missing: macOS forgets such a choice now and then.
        if edition == .appStore, access.fullDiskAccess != .granted {
            showsOnboarding = true
            return
        }
        guard !settings.value.hasFinishedFirstRun else { return }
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
