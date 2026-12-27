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
                SettingsGroup(title: L("Access"), problem: app.access.folderError ?? "") { homeFolderRow }
            } else {
                SettingsGroup(title: L("Access"), problem: app.access.helperError ?? "") {
                    fullDiskAccessRow
                    helperRow
                }
            }
            SettingsGroup(title: L("Cleaning")) {
                SettingsRow(first: true, title: L("Your own files"), detail: L("Documents, downloads, media and duplicate copies")) {
                    SettingsFixedValue(text: L("Move to Trash"))
                }
                SettingsRow(title: L("Caches and build folders"), detail: L("Anything an app or a build rebuilds on its own")) {
                    SBMenuButton(
                        [(id: SauberSettings.CacheRemoval.delete, title: L("Delete right away")), (id: .trash, title: L("Move to Trash"))],
                        selection: $settings.value.cacheRemoval, label: L("Caches and build folders"))
                }
                SettingsRow(title: L("Keep the cleaning log for"), detail: L("Every path removed, with its size")) {
                    SBMenuButton(
                        SettingsChoices.dayOptions([7, 30, 90], current: settings.value.logRetentionDays, title: SettingsChoices.days),
                        selection: $settings.value.logRetentionDays, label: L("Keep the cleaning log for"))
                }
            }
            SettingsGroup(title: L("Window"), problem: app.settingsActions.loginProblem) {
                SettingsRow(first: true, title: L("Appearance")) {
                    SBSegmented(
                        [SBSegment(SauberSettings.Appearance.system, L("Match system")), SBSegment(.light, L("Light")), SBSegment(.dark, L("Dark"))],
                        selection: $settings.value.appearance, label: L("Appearance"))
                }
                SettingsRow(title: L("Show sizes as")) {
                    SBMenuButton(
                        [(id: ByteUnits.decimal, title: L("Decimal, as Finder does")), (id: .binary, title: L("Binary"))],
                        selection: $settings.value.units, label: L("Show sizes as"))
                }
                SettingsRow(title: L("Open Sauber at login")) {
                    SBSwitch(Binding(
                        get: { app.settingsActions.opensAtLogin },
                        set: { on in Task { await app.settingsActions.setOpensAtLogin(on) } }), label: L("Open Sauber at login"))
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
            L("macOS still keeps Sauber out of \(Self.list(app.access.stillGuarded))")
        } else if state == .unknown {
            L("Could not tell: the folders macOS guards are not on this Mac")
        } else {
            L("Lets a scan see Mail, Safari and other apps' data")
        }
        return SettingsRow(first: true, title: L("Full Disk Access"), detail: detail) {
            switch state {
            case .granted where partly: Pill(L("Partly granted"), tone: .amber)
            case .granted: Pill(L("Granted"), tone: .accent, icon: .check)
            case .missing: Pill(L("Not granted"), tone: .amber)
            case .unknown: Pill(L("Not known"))
            }
            SBButton(L("Open Settings"), size: .small) {
                // With access missing, or covering only some folders, the guide comes along.
                if state == .granted, !partly {
                    app.access.open(.fullDiskAccess)
                } else {
                    app.accessGuide.start()
                }
            }
        }
    }

    /// The App Store edition sees the folders that were chosen for it, and no others.
    private var homeFolderRow: some View {
        let granted = app.access.fullDiskAccess == .granted
        return SettingsRow(
            first: true, title: L("Your home folder"),
            detail: granted ? L("Sauber looks only inside it") : L("Sauber sees nothing until you choose it")
        ) {
            if granted { Pill(L("Chosen"), tone: .accent, icon: .check) } else { Pill(L("Not chosen"), tone: .amber) }
            SBButton(granted ? L("Choose Again…") : L("Choose…"), size: .small) { app.access.chooseHomeFolder() }
        }
    }

    private var helperRow: some View {
        let status = app.access.helper
        let detail = switch status {
        case .needsApproval: L("Allow Sauber in System Settings, Login Items & Extensions")
        case .unavailable: L("This copy of Sauber is not signed to have a helper tool")
        default: L("Runs the few maintenance tasks that need your password")
        }
        return SettingsRow(title: L("Helper tool"), detail: detail) {
            switch status {
            case .installed:
                Pill(L("Installed"), tone: .accent, icon: .check)
                SBButton(L("Remove"), size: .small) {
                    Task { await app.access.removeHelper() }
                }
                .disabled(app.access.helperIsBusy)
            case .notInstalled:
                Pill(L("Not installed"))
                SBButton(L("Install"), size: .small) {
                    Task { await app.access.installHelper() }
                }
                .disabled(app.access.helperIsBusy)
            case .needsApproval:
                Pill(L("Needs approval"), tone: .amber)
                SBButton(L("Open Login Items"), size: .small) {
                    app.access.open(.loginItems)
                }
            case .unavailable:
                Pill(L("Unavailable"))
            case nil:
                Pill(L("Checking"))
            }
        }
    }

    /// "Mail", "Mail and Messages", "Mail, Safari and Messages".
    private static func list(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        if names.count == 1 { return last }
        return L("\(names.dropLast().joined(separator: ", ")) and \(last)")
    }
}
