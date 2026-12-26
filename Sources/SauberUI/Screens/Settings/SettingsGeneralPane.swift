import AppKit
import SauberCore
import SwiftUI

/// Settings, General: what macOS lets Sauber do, how things are removed, and the window.
struct SettingsGeneralPane: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        @Bindable var settings = app.settings
        VStack(spacing: 18) {
            if app.edition == .appStore {
                SettingsGroup(title: "Access", problem: app.access.folderError ?? "") { homeFolderRow }
            } else {
                SettingsGroup(title: "Access", problem: app.access.helperError ?? "") {
                    fullDiskAccessRow
                    helperRow
                }
            }
            SettingsGroup(title: "Cleaning") {
                SettingsRow(first: true, title: "Your own files", detail: "Documents, downloads, media and duplicate copies") {
                    SettingsFixedValue(text: "Move to Trash")
                }
                SettingsRow(title: "Caches and build folders", detail: "Anything an app or a build rebuilds on its own") {
                    SBMenuButton(
                        [(id: SauberSettings.CacheRemoval.delete, title: "Delete right away"), (id: .trash, title: "Move to Trash")],
                        selection: $settings.value.cacheRemoval, label: "Caches and build folders")
                }
                SettingsRow(title: "Keep the cleaning log for", detail: "Every path removed, with its size") {
                    SBMenuButton(
                        SettingsChoices.dayOptions([7, 30, 90], current: settings.value.logRetentionDays, title: SettingsChoices.days),
                        selection: $settings.value.logRetentionDays, label: "Keep the cleaning log for")
                }
            }
            SettingsGroup(title: "Window", problem: app.settingsActions.loginProblem) {
                SettingsRow(first: true, title: "Appearance") {
                    SBSegmented(
                        [SBSegment(SauberSettings.Appearance.system, "Match system"), SBSegment(.light, "Light"), SBSegment(.dark, "Dark")],
                        selection: $settings.value.appearance, label: "Appearance")
                }
                SettingsRow(title: "Show sizes as") {
                    SBMenuButton(
                        [(id: ByteUnits.decimal, title: "Decimal, as Finder does"), (id: .binary, title: "Binary")],
                        selection: $settings.value.units, label: "Show sizes as")
                }
                SettingsRow(title: "Open Sauber at login") {
                    SBSwitch(Binding(
                        get: { app.settingsActions.opensAtLogin },
                        set: { on in Task { await app.settingsActions.setOpensAtLogin(on) } }), label: "Open Sauber at login")
                }
            }
        }
        .task {
            guard !app.context.isDemo else { return }
            app.access.refresh()
            await app.settingsActions.syncLoginItem()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user may be coming back from System Settings, where Full Disk Access, the
            // helper tool and the login items are changed. The main window looks again as
            // well, but it may be closed while Settings is open.
            guard !app.context.isDemo else { return }
            app.access.refresh()
            Task { await app.settingsActions.syncLoginItem() }
        }
    }

    // MARK: - Access

    private var fullDiskAccessRow: some View {
        let state = app.access.fullDiskAccess
        let partly = state == .granted && !app.access.stillGuarded.isEmpty
        let detail: String = if partly {
            "macOS still keeps Sauber out of \(Self.list(app.access.stillGuarded))"
        } else if state == .unknown {
            "Could not tell: the folders macOS guards are not on this Mac"
        } else {
            "Lets a scan see Mail, Safari and other apps' data"
        }
        return SettingsRow(first: true, title: "Full Disk Access", detail: detail) {
            switch state {
            case .granted where partly: Pill("Partly granted", tone: .amber)
            case .granted: Pill("Granted", tone: .accent, icon: .check)
            case .missing: Pill("Not granted", tone: .amber)
            case .unknown: Pill("Not known")
            }
            SBButton("Open Settings", size: .small) {
                app.access.open(.fullDiskAccess)
            }
        }
    }

    /// The App Store edition sees the folders that were chosen for it, and no others.
    private var homeFolderRow: some View {
        let granted = app.access.fullDiskAccess == .granted
        return SettingsRow(
            first: true, title: "Your home folder",
            detail: granted ? "Sauber looks only inside it" : "Sauber sees nothing until you choose it"
        ) {
            if granted { Pill("Chosen", tone: .accent, icon: .check) } else { Pill("Not chosen", tone: .amber) }
            SBButton(granted ? "Choose Again…" : "Choose…", size: .small) { app.access.chooseHomeFolder() }
        }
    }

    private var helperRow: some View {
        let status = app.access.helper
        let detail = switch status {
        case .needsApproval: "Allow Sauber in System Settings, Login Items & Extensions"
        case .unavailable: "This copy of Sauber is not signed to have a helper tool"
        default: "Runs the few maintenance tasks that need your password"
        }
        return SettingsRow(title: "Helper tool", detail: detail) {
            switch status {
            case .installed:
                Pill("Installed", tone: .accent, icon: .check)
                SBButton("Remove", size: .small) {
                    Task { await app.access.removeHelper() }
                }
                .disabled(app.access.helperIsBusy)
            case .notInstalled:
                Pill("Not installed")
                SBButton("Install", size: .small) {
                    Task { await app.access.installHelper() }
                }
                .disabled(app.access.helperIsBusy)
            case .needsApproval:
                Pill("Needs approval", tone: .amber)
                SBButton("Open Login Items", size: .small) {
                    app.access.open(.loginItems)
                }
            case .unavailable:
                Pill("Unavailable")
            case nil:
                Pill("Checking")
            }
        }
    }

    /// "Mail", "Mail and Messages", "Mail, Safari and Messages".
    private static func list(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        if names.count == 1 { return last }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
