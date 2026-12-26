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
                title: "Weekly scan",
                trailing: weekly ? "\(SettingsChoices.weekday(s.scheduleWeekday))s at \(SettingsChoices.hour(s.scheduleHour))" : "Off",
                note: "The scan runs in the background and tells you what it found with a notification."
            ) {
                SettingsRow(first: true, title: "Scan every week", detail: "Runs on its own, also while Sauber is closed") {
                    SBSwitch(setting(\.weeklyScan), label: "Scan every week")
                }
                SettingsRow(title: "Day", dimmed: !weekly) {
                    SBMenuButton(
                        (1...7).map { (id: $0, title: SettingsChoices.weekday($0)) },
                        selection: setting(\.scheduleWeekday), label: "Day of the weekly scan")
                }
                SettingsRow(title: "Time", dimmed: !weekly) {
                    SBMenuButton(
                        (0...23).map { (id: $0, title: SettingsChoices.hour($0)) },
                        selection: setting(\.scheduleHour), label: "Time of the weekly scan")
                }
                SettingsRow(
                    title: "After a scheduled scan",
                    detail: s.afterScheduledScan == .reportOnly
                        ? "Nothing is removed until you open Sauber and choose Clean"
                        : "Removes only what a scan selects for you: data that rebuilds itself",
                    dimmed: !weekly
                ) {
                    SBMenuButton(
                        [(id: SauberSettings.AfterScheduledScan.reportOnly, title: "Report only"), (id: .cleanSafe, title: "Clean what is safe")],
                        selection: setting(\.afterScheduledScan), label: "After a scheduled scan")
                }
            } }
            SettingsGroup(title: "Free space") {
                SettingsRow(first: true, title: "Warn when free space is low", detail: "A notification when \(app.volume.name) runs short") {
                    SBSwitch(setting(\.warnWhenSpaceIsLow), label: "Warn when free space is low")
                }
                SettingsRow(
                    title: "Warn below", detail: "\(Fmt.size(app.volume.freeBytes, s.units)) is free now",
                    dimmed: !s.warnWhenSpaceIsLow
                ) {
                    SBMenuButton(
                        SettingsChoices.sizeOptions(
                            [(5, .gigabytes), (10, .gigabytes), (20, .gigabytes), (50, .gigabytes), (100, .gigabytes)],
                            current: s.lowSpaceBytes, units: s.units),
                        selection: setting(\.lowSpaceBytes), label: "Warn below")
                }
            }
            if !actions.scheduleProblem.isEmpty {
                SettingsProblemLine(text: actions.scheduleProblem)
            } else if actions.scheduleIsMissing {
                SettingsProblemLine(
                    text: "The weekly scan is switched on, but macOS does not have it scheduled.",
                    actionTitle: "Schedule Again"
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
