import AppKit
import SauberCore
import SwiftUI

/// Settings, Schedule: the weekly scan that runs without the app, and the low-space warning.
/// A change is handed to macOS first and saved only if macOS took it, so the settings never
/// claim a schedule that is not there. Handing it over writes a file and may start a tool,
/// so it is done off the main actor; the controls show the change meanwhile.
struct SettingsSchedulePane: View {
    @Environment(AppModel.self) private var app
    /// Why the last change was not taken.
    @State private var problem = ""
    /// The weekly scan is switched on, but macOS does not have it scheduled.
    @State private var isMissing = false
    /// The schedule as the controls show it while a change is on its way to macOS.
    @State private var pending: SauberSettings?
    /// The change being handed to macOS. The next one waits for it, so they arrive in order.
    @State private var work: Task<Void, Never>?

    var body: some View {
        let s = pending ?? app.settings.value
        let weekly = s.weeklyScan
        VStack(spacing: 18) {
            SettingsGroup(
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
            }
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
            if !problem.isEmpty {
                SettingsProblemLine(text: problem)
            } else if isMissing {
                SettingsProblemLine(
                    text: "The weekly scan is switched on, but macOS does not have it scheduled.",
                    actionTitle: "Schedule Again"
                ) {
                    apply(app.settings.value)
                }
            }
        }
        .task { await check() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await check() }
        }
    }

    /// A binding to one schedule setting that goes through `apply`.
    private func setting<Value: Equatable & Sendable>(
        _ keyPath: WritableKeyPath<SauberSettings, Value> & Sendable
    ) -> Binding<Value> {
        Binding(
            get: { (pending ?? app.settings.value)[keyPath: keyPath] },
            set: { newValue in
                // A change builds on the one still on its way, so neither is lost.
                var next = pending ?? app.settings.value
                guard next[keyPath: keyPath] != newValue else { return }
                next[keyPath: keyPath] = newValue
                apply(next)
            })
    }

    /// Hands the schedule to macOS and saves the settings if that worked. If it did not,
    /// the settings stay as they were and the pane says why.
    private func apply(_ next: SauberSettings) {
        if app.context.isDemo {
            app.settings.value = next
            return
        }
        pending = next
        let earlier = work
        work = Task {
            await earlier?.value
            if let failure = await Self.schedule(next) {
                problem = "The schedule was not changed. \(AccessModel.words(failure))"
            } else {
                save(next)
                problem = ""
            }
            // A later change is still waiting if the controls have moved on from this one.
            if pending == next { pending = nil }
            await check()
        }
    }

    /// Saves the schedule's own settings. Anything else that changed while macOS was busy
    /// (in another window) is left as it is now.
    private func save(_ next: SauberSettings) {
        var value = app.settings.value
        value.weeklyScan = next.weeklyScan
        value.scheduleWeekday = next.scheduleWeekday
        value.scheduleHour = next.scheduleHour
        value.afterScheduledScan = next.afterScheduledScan
        value.warnWhenSpaceIsLow = next.warnWhenSpaceIsLow
        value.lowSpaceBytes = next.lowSpaceBytes
        let old = app.settings.value
        app.settings.value = value
        app.notificationsMayBeNeeded(from: old, to: value)
    }

    /// Compares what the settings say with what macOS has.
    private func check() async {
        guard !app.context.isDemo else { return }
        guard app.settings.value.weeklyScan else {
            isMissing = false
            return
        }
        let scheduled = await Self.isScheduled()
        isMissing = app.settings.value.weeklyScan && !scheduled
    }

    /// Installs, changes or removes the schedule, off the main actor. Returns what went
    /// wrong, or nil.
    private nonisolated static func schedule(_ settings: SauberSettings) async -> (any Error)? {
        await Task.detached(priority: .userInitiated) { () -> (any Error)? in
            do {
                try ScheduledScan.apply(settings)
                return nil
            } catch {
                return error
            }
        }.value
    }

    /// Whether macOS has the weekly scan scheduled, asked off the main actor.
    private nonisolated static func isScheduled() async -> Bool {
        await Task.detached(priority: .userInitiated) { ScheduledScan.isInstalled }.value
    }
}
