import SauberCore
import SwiftUI

/// The Developer section: five panels of caches, simulators, build folders and containers
/// in two columns, each row with its evidence, and one Clean button.
public struct DeveloperScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    @State private var confirmsData = false

    public init() {}

    public var body: some View {
        let model = app.developer
        ScreenScaffold(SectionID.developer.title, tools: { tools(model) }) {
            if let report = model.report {
                SummaryLine(app.size(report.totals.foundBytes), summary(report, model))
                if report.groups.isEmpty {
                    DeveloperMessagePanel(icon: .check, text: app.edition.has(.tools)
                        ? L("Nothing to clear. No package caches, simulators, build folders or containers were found.")
                        : L("Nothing to clear. No package caches or build folders were found."))
                } else {
                    panels(report, model)
                }
                footer(report, model)
            } else {
                SummaryLine(app.size(0), L("Developer has not been scanned yet."))
                if model.phase.isScanning {
                    DeveloperMessagePanel(icon: nil, text: activity(model))
                } else {
                    DeveloperMessagePanel(
                        icon: .code,
                        text: L("A scan measures package caches, Xcode's leftovers, build folders, containers and AI tools. It only reads."))
                }
                FooterBar(L("Scanning changes nothing.")) {
                    SBButton(L("Scan Developer"), kind: .primary, size: .large) { Task { await model.scan() } }
                        .disabled(model.isBusy)
                }
            }
        }
        .onAppear {
            model.applyScope(app.settings.value.developerScope)
            // The Overview cleaned this section since the last look: what is listed is gone.
            if model.isOutdated { Task { await model.scan() } }
        }
        .onChange(of: app.settings.value.developerScope) { _, new in model.applyScope(new) }
        .confirmationDialog(
            "Remove data that cannot be recreated?", isPresented: $confirmsData, titleVisibility: .visible
        ) {
            Button("Clean \(app.size(model.selectedBytes))", role: .destructive) { Task { await clean(model) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You selected \(model.selectedRowsHoldingData.map(\.title).joined(separator: ", ")). Sauber never selects these for you, because they hold data.")
        }
    }

    // MARK: - Title bar

    @ViewBuilder
    private func tools(_ model: DeveloperModel) -> some View {
        let scope = Binding<SauberSettings.DeveloperScope>(
            get: { model.scope },
            set: { app.settingsActions.setDeveloperScope($0) })
        SBSegmented(
            [SBSegment(SauberSettings.DeveloperScope.staleOnly, L("Stale only")), SBSegment(.everything, L("Everything"))],
            selection: scope, label: L("What to select"))
            .disabled(model.isCleaning)
        SBButton(L("Rescan"), icon: .refresh) { Task { await model.scan() } }
            .disabled(model.isBusy)
    }

    // MARK: - Words

    private func summary(_ report: DeveloperReport, _ model: DeveloperModel) -> String {
        let areas = report.areasWithFindings
        // Virtual machines a tool keeps on an external drive are listed, but they are not
        // under the home folder and removing them wins no space on the Mac.
        let elsewhere = report.otherDiskBytes
        let more = elsewhere > 0 ? " " + L("Another \(app.size(elsewhere)) is on other disks.") : ""
        guard report.totals.foundBytes > 0 else {
            return elsewhere > 0 ? L("found under your home folder.") + more : L("found. There is nothing to clear here.")
        }
        let selected = model.selectedBytes - model.selectedBytesOnOtherDisks
        return (selected > 0
            ? L("found in \(areas) areas under your home folder. \(app.size(selected)) of it is selected.")
            : L("found in \(areas) areas under your home folder. Nothing is selected.")) + more
    }

    private func activity(_ model: DeveloperModel) -> String {
        if case .scanning(let what) = model.phase, !what.isEmpty { return L("Looking at \(what)") }
        return L("Looking at caches and build folders")
    }

    private func footerNote(_ report: DeveloperReport, _ model: DeveloperModel) -> String {
        if model.isCleaning {
            let title = model.cleanProgress?.title ?? ""
            return title.isEmpty ? L("Clearing…") : L("Clearing \(title)…")
        }
        if model.phase.isScanning { return activity(model) }
        if let done = model.lastClean {
            return (model.lastCleanWasStopped ? L("Stopped.") + Localization.gap : "") + cleanResult(done)
        }
        if let note = report.notes.first { return note }
        return L("Every row shows the folder or the exact command Sauber runs. What holds data is marked and never selected for you.")
    }

    /// "41.6 GB cleared. 2 things were left alone: Xcode is open."
    private func cleanResult(_ summary: CleanSummary) -> String {
        var text = L("\(app.size(summary.freedBytes)) cleared.")
        let skipped = summary.outcomes.filter { $0.skipped != nil }
        let failed = summary.outcomes.filter { !$0.failures.isEmpty }
        // Some reasons are whole sentences that end with a full stop of their own.
        if let first = skipped.first, let why = first.skipped?.trimmingCharacters(in: ["."]) {
            text += Localization.gap + (skipped.count == 1
                ? L("\(first.title) was left alone: \(why).")
                : L("\(skipped.count) things were left alone, the first because \(why)."))
        }
        if let first = failed.first, let why = first.failures.first {
            text += Localization.gap + (failed.count == 1
                ? L("\(first.title) could not be cleared: \(why)")
                : L("\(failed.count) things could not be cleared, the first because \(why)"))
        }
        return text
    }

    // MARK: - Panels

    private func panels(_ report: DeveloperReport, _ model: DeveloperModel) -> some View {
        let left: [DeveloperGroupID] = [.packageCaches, .containers, .virtualMachines, .worktrees]
        let right: [DeveloperGroupID] = [.xcode, .emulators, .buildFolders, .aiTools]
        return ScrollView {
            HStack(alignment: .top, spacing: 14) {
                column(report.groups.filter { left.contains($0.id) }, report, model)
                column(report.groups.filter { right.contains($0.id) }, report, model)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .bringsAgentRows(report.rows.map(\.id))
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func column(_ groups: [DeveloperGroup], _ report: DeveloperReport, _ model: DeveloperModel) -> some View {
        VStack(spacing: 14) {
            ForEach(groups) { group in
                DeveloperPanel(group: group, staleDays: report.staleBuildFolderDays, model: model)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    // MARK: - Footer

    private func footer(_ report: DeveloperReport, _ model: DeveloperModel) -> some View {
        FooterBar(footerNote(report, model)) {
            if model.isCleaning {
                HStack(spacing: 10) {
                    Spinner(size: 16)
                    Text("Cleaning").font(.sb(14, .semibold))
                }
                .padding(.horizontal, 22)
                .frame(height: 40)
            } else {
                SBButton(L("Clean \(app.size(model.selectedBytes))"), kind: .primary, size: .large) {
                    if model.selectedRowsHoldingData.isEmpty {
                        Task { await clean(model) }
                    } else {
                        confirmsData = true
                    }
                }
                .disabled(model.selectedBytes == 0 || model.isBusy)
            }
        }
    }

    private func clean(_ model: DeveloperModel) async {
        await model.clean()
        app.refreshVolume()
    }
}

/// A panel with one message in the middle, for "not scanned yet" and "nothing found".
private struct DeveloperMessagePanel: View {
    @Environment(\.theme) private var t
    let icon: Icon?
    let text: String

    var body: some View {
        Panel {
            VStack(spacing: 12) {
                if let icon { IconTile(icon, size: 36, tone: .accent) } else { Spinner(size: 22) }
                Text(text).font(.sb(13)).foregroundStyle(t.ink2).multilineTextAlignment(.center)
                    .lineLimit(3).truncationMode(.middle).frame(maxWidth: 460)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
