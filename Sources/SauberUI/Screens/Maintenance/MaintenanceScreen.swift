import AppKit
import SauberCore
import SwiftUI

/// Maintenance: six tasks macOS will not run for you, what Sauber did lately, the weekly
/// routine and the helper tool.
public struct MaintenanceScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    /// The task waiting for a yes before it runs.
    @State private var asking: MaintenanceTaskID?
    /// The width the screen has, to tell a narrow window from a wide one.
    @State private var width: CGFloat = 1044

    public init() {}

    public var body: some View {
        let model = app.maintenance
        ScreenScaffold(app.title(of: .maintenance)) {
            if !app.edition.has(.maintenance) {
                // The App Store edition runs no system tools, so there are no tasks: what is
                // left of this screen is the record of what Sauber removed.
                let rows = model.report?.activity ?? []
                SummaryLine(
                    rows.isEmpty ? "Nothing yet" : Fmt.count(rows.count, "entry", "entries"),
                    "Everything Sauber removes is written down here, with each path and its size.")
                ActivityPanel(
                    rows: Array(rows.prefix(14)),
                    retentionDays: model.report?.logRetentionDays ?? app.settings.value.logRetentionDays)
                    .frame(maxHeight: .infinity, alignment: .top)
                FooterBar("What went to the Trash can be put back from Large & Old Files, Duplicates and Applications.")
            } else {
            SummaryLine(model.figure, MaintenanceReport.summaryText)
            HStack(alignment: .top, spacing: 14) {
                // As many lines of activity as the window has room for; a window too short
                // for even the fewest scrolls.
                ViewThatFits(in: .vertical) {
                    mainColumn(activityRows: 8)
                    mainColumn(activityRows: 5)
                    mainColumn(activityRows: 3)
                    ScrollView { mainColumn(activityRows: 3) }.bringsAgentRows(model.tasks.map(\.id))
                }
                .frame(maxWidth: .infinity, alignment: .top)
                VStack(spacing: 14) {
                    RoutinePanel()
                    HelperPanel()
                }
                .frame(width: 300)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            FooterBar(MaintenanceReport.footnote)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task {
            await model.refresh()
            if app.edition.has(.weeklyScan) { await model.reconcileSchedule(app.settings.value) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refresh() }
        }
        .confirmationDialog(
            asking?.title ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
            titleVisibility: .visible, presenting: asking
        ) { id in
            Button("Run") {
                Task { await model.run(id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { id in
            Text(id.confirmation ?? "")
        }
    }

    /// Below this width a row has no room for the note beside its button, so the note
    /// moves under the row's text.
    private static let narrowBelow: CGFloat = 960

    private func mainColumn(activityRows: Int) -> some View {
        let model = app.maintenance
        return VStack(spacing: 14) {
            Panel {
                VStack(spacing: 0) {
                    ForEach(Array(model.tasks.enumerated()), id: \.element.id) { index, task in
                        if index > 0 { Hairline() }
                        TaskRow(
                            task: task, helper: model.helper, isRunning: model.running.contains(task.id),
                            problem: model.problems[task.id], isReady: model.report != nil && !model.helperBusy,
                            isNarrow: width < Self.narrowBelow,
                            run: { start(task.id) },
                            getHelper: { Task { await model.installHelper() } })
                            .agentPlace(.row, task.title, id: task.id.rawValue)
                            .id(task.id)
                    }
                }
            }
            ActivityPanel(
                rows: Array((model.report?.activity ?? []).prefix(activityRows)),
                retentionDays: model.report?.logRetentionDays ?? app.settings.value.logRetentionDays)
        }
    }

    /// Runs a task, after a question for the ones that take long or change a lot.
    private func start(_ id: MaintenanceTaskID) {
        if id.confirmation != nil {
            asking = id
        } else {
            Task { await app.maintenance.run(id) }
        }
    }
}

// MARK: - A task

/// One task: what it is for, when it last ran, and its button.
private struct TaskRow: View {
    @Environment(\.theme) private var t
    let task: MaintenanceTask
    let helper: HelperStatus
    let isRunning: Bool
    let problem: String?
    /// False until the first read is in and while the helper is being installed.
    let isReady: Bool
    /// The window is narrow: the note goes under the text instead of beside the button.
    let isNarrow: Bool
    let run: () -> Void
    let getHelper: () -> Void

    /// The task runs through the helper and the helper is not there to run it.
    private var lacksHelper: Bool { task.needsHelper && helper != .installed }

    var body: some View {
        HStack(spacing: 14) {
            IconTile(MaintenanceIcons.icon(task.id), size: 34, tone: task.highlighted ? .accent : .neutral)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(task.title).font(.sb(13.5, .semibold)).lineLimit(1)
                    if task.needsHelper {
                        SBIcon(.lock, size: 14).foregroundStyle(t.ink3)
                            .accessibilityElement()
                            .accessibilityLabel("Runs through the helper tool")
                    }
                }
                Text(task.text).font(.sb(12.5)).lineSpacing(2).foregroundStyle(t.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    // Breaks the longest line where the design does.
                    .padding(.trailing, 8)
                if let problem {
                    Text(problem).font(.sb(12)).foregroundStyle(t.amber).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if isNarrow { note.padding(.top, 2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isNarrow { note.frame(width: 150, alignment: .trailing) }
            button
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 74)
        .hoverRow()
        // The evidence: exactly what the button runs.
        .help(task.command)
    }

    /// The quiet words beside the button.
    @ViewBuilder private var note: some View {
        if isRunning {
            HStack(spacing: 7) {
                Spinner(size: 14)
                Text("Running").font(.sb(12)).foregroundStyle(t.ink3)
            }
        } else {
            Text(noteText).font(.sb(12)).foregroundStyle(t.ink3).tabular().lineLimit(1)
        }
    }

    private var noteText: String {
        guard lacksHelper else { return task.meta }
        switch helper {
        case .notInstalled: return "Needs the helper tool"
        case .needsApproval: return "Waiting to be allowed"
        case .unavailable, .installed: return "No helper in this copy"
        }
    }

    @ViewBuilder private var button: some View {
        if lacksHelper, helper == .notInstalled {
            SBButton("Install", icon: .lock, action: getHelper).disabled(!isReady)
        } else if lacksHelper, helper == .needsApproval {
            SBButton("Allow", icon: .lock, action: getHelper).disabled(!isReady)
        } else {
            SBButton("Run", kind: task.highlighted && !lacksHelper ? .accentGhost : .glass, icon: .play, action: run)
                .disabled(lacksHelper || isRunning || !isReady)
                .accessibilityLabel("Run \(task.title)")
        }
    }
}

/// The icon of each task.
private enum MaintenanceIcons {
    static func icon(_ id: MaintenanceTaskID) -> Icon {
        switch id {
        case .thinSnapshots: .clock
        case .flushDNS: .globe
        case .reindexSpotlight: .search
        case .resetPermissions: .folder
        case .verifyDisk: .drive
        case .resetQuickLook: .eye
        }
    }
}

// MARK: - Recent activity

/// The newest lines of the activity log: when, what, result.
private struct ActivityPanel: View {
    @Environment(\.theme) private var t
    let rows: [MaintenanceActivity]
    let retentionDays: Int

    private let rowHeight: CGFloat = 36

    var body: some View {
        Panel {
            VStack(spacing: 0) {
                PanelHeader(
                    "Recent activity", icon: .doc,
                    trailing: "Kept for \(retentionDays) \(retentionDays == 1 ? "day" : "days")")
                Hairline()
                if rows.isEmpty {
                    Text("Nothing yet. Scans, cleans and maintenance tasks are listed here as they happen.")
                        .font(.sb(12.5)).foregroundStyle(t.ink3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                } else {
                    SBTable(columns: columns, rows: rows, rowHeight: rowHeight, showsHeader: false, scrolls: false)
                        .frame(height: CGFloat(rows.count) * rowHeight)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 4)
                }
            }
        }
    }

    private var columns: [SBColumn<MaintenanceActivity>] {
        [
            SBColumn("When", width: 0.20) { Num($0.when ?? Fmt.dayAndTime($0.date)) },
            SBColumn("What", width: 0.36) { Text($0.what).font(.sb(12.5, .medium)).lineLimit(1) },
            SBColumn("Result", width: 0.44, alignment: .trailing) { Num($0.result) },
        ]
    }
}

// MARK: - Routine

/// The weekly scan and the low-space warning. The switches change the settings and then
/// bring the launch agent in line with them.
private struct RoutinePanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        let settings = app.settings
        Panel {
            VStack(spacing: 0) {
                PanelHeader("Routine", icon: .calendar)
                SettingRow("Scan every week", ScheduledScan.summary(settings.value)) {
                    SBSwitch(
                        Binding(get: { settings.value.weeklyScan }, set: { change(\.weeklyScan, to: $0) }),
                        label: "Scan every week")
                }
                SettingRow(
                    "After a scheduled scan",
                    settings.value.afterScheduledScan == .cleanSafe ? "Clears only what is safe to clear" : nil
                ) {
                    SBMenuButton(
                        [(id: SauberSettings.AfterScheduledScan.reportOnly, title: "Report only"),
                         (id: SauberSettings.AfterScheduledScan.cleanSafe, title: "Clean up")],
                        selection: Binding(
                            get: { settings.value.afterScheduledScan },
                            set: { change(\.afterScheduledScan, to: $0) }),
                        label: "After a scheduled scan")
                }
                SettingRow("Warn when free space is low", lowSpaceNote) {
                    SBSwitch(
                        Binding(
                            get: { settings.value.warnWhenSpaceIsLow },
                            set: { change(\.warnWhenSpaceIsLow, to: $0) }),
                        label: "Warn when free space is low")
                }
                if let problem = [app.settingsActions.scheduleProblem, app.maintenance.scheduleProblem ?? ""].first(where: { !$0.isEmpty }) {
                    Hairline()
                    Text(problem).font(.sb(12)).foregroundStyle(t.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    /// The level below which Sauber warns, in words.
    private var lowSpaceNote: String {
        // The sample data follows the mockup; the real setting is a size.
        if app.context.isDemo { return "Below 10% of the disk" }
        return "Below \(Fmt.size(app.settings.value.lowSpaceBytes, app.units)) free"
    }

    private func change<Value: Sendable>(_ setting: WritableKeyPath<SauberSettings, Value> & Sendable, to new: Value) {
        Task { await app.settingsActions.changeSchedule { $0[keyPath: setting] = new } }
    }
}

/// One setting: a name, a quiet line under it, and its control on the right.
private struct SettingRow<Control: View>: View {
    @Environment(\.theme) private var t
    let title: String
    let text: String?
    let control: Control

    init(_ title: String, _ text: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.text = text
        self.control = control()
    }

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.sb(13, .medium)).lineLimit(1)
                    if let text {
                        Text(text).font(.sb(12)).foregroundStyle(t.ink3).tabular().lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                control
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
        }
    }
}

// MARK: - Helper tool

/// The helper's state, what it is for, and the buttons to install or remove it.
private struct HelperPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        let model = app.maintenance
        Panel {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    IconTile(.lock, size: 28)
                    Text("Helper tool").font(.sb(13.5, .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if model.helperBusy {
                        Spinner(size: 16)
                    } else {
                        pill(model.helper)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 46)

                Text(explanation(model.helper))
                    .font(.sb(12.5)).lineSpacing(3).foregroundStyle(t.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)

                if let problem = model.helperProblem {
                    Text(problem).font(.sb(12)).foregroundStyle(t.amber)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                }

                if model.helper != .unavailable {
                    Hairline()
                    HStack(spacing: 8) {
                        buttons(model)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                    // Not while a task is running: removing the helper would cut it off.
                    .disabled(model.helperBusy || model.report == nil || !model.running.isEmpty)
                }
            }
        }
    }

    @ViewBuilder private func pill(_ status: HelperStatus) -> some View {
        switch status {
        case .installed: Pill("Installed", tone: .accent, icon: .check)
        case .needsApproval: Pill("Waiting for you", tone: .amber)
        case .notInstalled: Pill("Not installed")
        case .unavailable: Pill("Not available")
        }
    }

    private func explanation(_ status: HelperStatus) -> String {
        switch status {
        case .installed, .notInstalled:
            "Tasks marked with a lock change system settings, so they run through a small helper that asks for your password once. It does nothing unless Sauber asks."
        case .needsApproval:
            "The helper is installed and waits to be allowed. Turn Sauber on under Login Items in System Settings, then come back."
        case .unavailable:
            "Tasks marked with a lock change system settings and need a small helper. This copy of Sauber has none: only a copy signed by its developer can install it."
        }
    }

    @ViewBuilder private func buttons(_ model: MaintenanceModel) -> some View {
        switch model.helper {
        case .installed:
            SBButton("Remove", kind: .ghost, size: .small) { Task { await model.removeHelper() } }
                .accessibilityLabel("Remove the helper tool")
        case .needsApproval:
            SBButton("Open Login Items", size: .small) { Task { await model.installHelper() } }
            SBButton("Remove", kind: .ghost, size: .small) { Task { await model.removeHelper() } }
                .accessibilityLabel("Remove the helper tool")
        case .notInstalled:
            SBButton("Install", size: .small, icon: .lock) { Task { await model.installHelper() } }
                .accessibilityLabel("Install the helper tool")
        case .unavailable:
            EmptyView()
        }
    }
}
