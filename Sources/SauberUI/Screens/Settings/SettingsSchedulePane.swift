import AppKit
import SauberCore
import SwiftUI

/// Settings, Schedule: the weekly scan that runs without the app, and the low-space warning.
/// A change is handed to macOS first and saved only if macOS took it, so the settings never
/// claim a schedule that is not there. Handing it over writes a file and may start a tool,
/// so `SettingsActions` does it off the main actor; the controls show the change meanwhile.
struct SettingsSchedulePane: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let actions = app.settingsActions
        let s = actions.schedule
        let weekly = s.weeklyScan
        VStack(spacing: 18) {
            if app.edition.has(.weeklyScan) { SettingsGroup(
                title: L("Weekly scan"),
                trailing: weekly ? SettingsChoices.weekly(s.scheduleWeekday, hour: s.scheduleHour) : L("Off"),
                note: L("The scan runs in the background and tells you what it found with a notification.")
            ) {
                SettingsRow(first: true, title: L("Scan every week"), detail: L("Runs on its own, also while Sauber is closed")) {
                    SBSwitch(setting(\.weeklyScan), label: L("Scan every week"))
                }
                SettingsRow(title: L("Day"), dimmed: !weekly) {
                    SBMenuButton(
                        (1...7).map { (id: $0, title: SettingsChoices.weekdayName($0)) },
                        selection: setting(\.scheduleWeekday), label: L("Day of the weekly scan"))
                }
                SettingsRow(title: L("Time"), dimmed: !weekly) {
                    SBMenuButton(
                        (0...23).map { (id: $0, title: SettingsChoices.hour($0)) },
                        selection: setting(\.scheduleHour), label: L("Time of the weekly scan"))
                }
                SettingsRow(
                    title: L("After a scheduled scan"),
                    detail: s.afterScheduledScan == .reportOnly
                        ? L("Nothing is removed until you open Sauber and choose Clean")
                        : L("Removes only what a scan selects for you: data that rebuilds itself"),
                    dimmed: !weekly
                ) {
                    SBMenuButton(
                        [(id: SauberSettings.AfterScheduledScan.reportOnly, title: L("Report only")), (id: .cleanSafe, title: L("Clean what is safe"))],
                        selection: setting(\.afterScheduledScan), label: L("After a scheduled scan"))
                }
            } }
            SettingsGroup(title: L("Free space")) {
                SettingsRow(first: true, title: L("Warn when free space is low"), detail: L("A notification when \(app.volume.name) runs short")) {
                    SBSwitch(setting(\.warnWhenSpaceIsLow), label: L("Warn when free space is low"))
                }
                SettingsRow(
                    title: L("Warn below"), detail: L("\(Fmt.size(app.volume.freeBytes, s.units)) is free now"),
                    dimmed: !s.warnWhenSpaceIsLow
                ) {
                    SBMenuButton(
                        SettingsChoices.sizeOptions(
                            [(5, .gigabytes), (10, .gigabytes), (20, .gigabytes), (50, .gigabytes), (100, .gigabytes)],
                            current: s.lowSpaceBytes, units: s.units),
                        selection: setting(\.lowSpaceBytes), label: L("Warn below"))
                }
            }
            if !actions.scheduleProblem.isEmpty {
                SettingsProblemLine(text: actions.scheduleProblem)
            } else if actions.scheduleIsMissing {
                SettingsProblemLine(
                    text: L("The weekly scan is switched on, but macOS does not have it scheduled."),
                    actionTitle: L("Schedule Again")
                ) {
                    Task { await actions.scheduleAgain() }
                }
            }
        }
        .task { await actions.checkSchedule() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await actions.checkSchedule() }
        }
    }

    /// A binding to one schedule setting that goes through macOS first.
    private func setting<Value: Equatable & Sendable>(
        _ keyPath: WritableKeyPath<SauberSettings, Value> & Sendable
    ) -> Binding<Value> {
        Binding(
            get: { app.settingsActions.schedule[keyPath: keyPath] },
            set: { newValue in
                guard app.settingsActions.schedule[keyPath: keyPath] != newValue else { return }
                Task { await app.settingsActions.changeSchedule { $0[keyPath: keyPath] = newValue } }
            })
    }
}
