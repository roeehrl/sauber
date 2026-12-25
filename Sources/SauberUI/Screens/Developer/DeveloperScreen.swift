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
                    .padding(.top, Self.summaryInset.top)
                    .padding(.bottom, Self.summaryInset.bottom)
                if report.groups.isEmpty {
                    DeveloperMessagePanel(icon: .check, text: "Nothing to clear. No package caches, simulators, build folders or containers were found.")
                } else {
                    panels(report, model)
                }
                footer(report, model)
            } else {
                SummaryLine(app.size(0), "Developer has not been scanned yet.")
                    .padding(.top, Self.summaryInset.top)
                    .padding(.bottom, Self.summaryInset.bottom)
                if model.phase.isScanning {
                    DeveloperMessagePanel(icon: nil, text: activity(model))
                } else {
                    DeveloperMessagePanel(
                        icon: .code,
                        text: "A scan measures package caches, Xcode's leftovers, build folders, containers and AI tools. It only reads.")
                }
                footerBar("Scanning changes nothing.") {
                    SBButton("Scan Developer", kind: .primary, size: .large) { Task { await model.scan() } }
                        .disabled(model.isBusy)
                }
            }
        }
        .onAppear { model.applyScope(app.settings.value.developerScope) }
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

    /// The summary line stands a little lower in the mockup than `SummaryLine` puts it, and
    /// the panels start a little further below it.
    private static let summaryInset = (top: CGFloat(2), bottom: CGFloat(4))

    // MARK: - Title bar

    @ViewBuilder
    private func tools(_ model: DeveloperModel) -> some View {
        let scope = Binding<SauberSettings.DeveloperScope>(
            get: { model.scope },
            set: { new in
                app.settings.value.developerScope = new
                model.applyScope(new)
            })
        SBSegmented(
            [SBSegment(SauberSettings.DeveloperScope.staleOnly, "Stale only"), SBSegment(.everything, "Everything")],
            selection: scope, label: "What to select")
            .disabled(model.isCleaning)
        SBButton("Rescan", icon: .refresh) { Task { await model.scan() } }
            .disabled(model.isBusy)
    }

    // MARK: - Words

    private func summary(_ report: DeveloperReport, _ model: DeveloperModel) -> String {
        let areas = report.areasWithFindings
        guard report.totals.foundBytes > 0 else { return "found. There is nothing to clear here." }
        let found = "found in \(areas) \(areas == 1 ? "area" : "areas") under your home folder."
        let selected = model.selectedBytes
        return selected > 0 ? "\(found) \(app.size(selected)) of it is selected." : "\(found) Nothing is selected."
    }

    private func activity(_ model: DeveloperModel) -> String {
        if case .scanning(let what) = model.phase, !what.isEmpty { return "Looking at \(what)" }
        return "Looking at caches, simulators and build folders"
    }

    private func footerNote(_ report: DeveloperReport, _ model: DeveloperModel) -> String {
        if model.isCleaning {
            let title = model.cleanProgress?.title ?? ""
            return title.isEmpty ? "Clearing…" : "Clearing \(title)…"
        }
        if model.phase.isScanning { return activity(model) }
        if let done = model.lastClean { return cleanResult(done) }
        if let note = report.notes.first { return note }
        return "Every row shows the folder or the exact command Sauber runs. Nothing here holds your own work."
    }

    /// "41.6 GB cleared. 2 things were left alone: Xcode is open."
    private func cleanResult(_ summary: CleanSummary) -> String {
        var text = "\(app.size(summary.freedBytes)) cleared."
        let skipped = summary.outcomes.filter { $0.skipped != nil }
        let failed = summary.outcomes.filter { !$0.failures.isEmpty }
        if let first = skipped.first, let why = first.skipped {
            text += skipped.count == 1
                ? " \(first.title) was left alone: \(why)."
                : " \(skipped.count) things were left alone, the first because \(why)."
        }
        if let first = failed.first, let why = first.failures.first {
            text += failed.count == 1
                ? " \(first.title) could not be cleared: \(why)"
                : " \(failed.count) things could not be cleared, the first because \(why)"
        }
        return text
    }

    // MARK: - Panels

    private func panels(_ report: DeveloperReport, _ model: DeveloperModel) -> some View {
        let left: [DeveloperGroupID] = [.packageCaches, .containers]
        let right: [DeveloperGroupID] = [.xcode, .buildFolders, .aiTools]
        return ScrollView {
            HStack(alignment: .top, spacing: 14) {
                column(report.groups.filter { left.contains($0.id) }, report, model)
                column(report.groups.filter { right.contains($0.id) }, report, model)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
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
        footerBar(footerNote(report, model)) {
            if model.isCleaning {
                HStack(spacing: 10) {
                    Spinner(size: 16)
                    Text("Cleaning").font(.sb(14, .semibold))
                }
                .padding(.horizontal, 22)
                .frame(height: 40)
            } else {
                SBButton("Clean \(app.size(model.selectedBytes))", kind: .primary, size: .large) {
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

    /// The footer at the height the mockup gives it: 76 points, four more than `FooterBar`.
    private func footerBar<Buttons: View>(_ note: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        FooterBar(note, buttons: buttons).padding(.vertical, 2)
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
