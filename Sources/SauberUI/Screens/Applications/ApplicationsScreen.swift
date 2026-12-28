import AppKit
import SauberCore
import SwiftUI

/// Applications: every app with its data, the ones not opened in six months, leftovers of
/// apps that are gone, and the apps that have an update. The list is on the left, the
/// inspector with "What goes" on the right.
public struct ApplicationsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    @Environment(\.byteUnits) private var units

    public init() {}

    public var body: some View {
        @Bindable var model = app.applications
        ScreenScaffold(SectionID.applications.title, tools: {
            SBSegmented(
                ApplicationsModel.Tab.allCases.filter { $0 != .updates || app.edition.has(.appUpdates) }.map { tab in
                    SBSegment(tab, tab.title, count: model.report == nil ? nil : ByteFormat.count(model.count(tab)))
                },
                selection: $model.tab, label: L("Filter apps"))
            SBSearchField($model.search, placeholder: model.tab == .leftovers ? L("Search leftovers") : L("Search apps"), width: 170)
        }) {
            if model.report == nil {
                AppsNotScanned(model: model)
            } else {
                SummaryLine(model.summaryFigure, model.summaryText(units))
                HStack(alignment: .top, spacing: 14) {
                    AppsListPanel(model: model)
                    AppsInspector(model: model)
                }
                .frame(maxHeight: .infinity)
                FooterBar(model.footerNote(units)) {
                    PutBackButton()
                    footerButton(model)
                }
            }
        }
        .alert(
            model.pending.map { model.question($0, units).title } ?? "",
            isPresented: Binding(get: { model.pending != nil }, set: { if !$0 { model.pending = nil } }),
            presenting: model.pending
        ) { pending in
            Button(model.question(pending, units).action, role: .destructive) {
                Task { await model.confirm(pending) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text(model.question(pending, units).message)
        }
    }

    /// The one action of the list that is showing.
    @ViewBuilder
    private func footerButton(_ model: ApplicationsModel) -> some View {
        switch model.tab {
        case .all, .unused:
            let n = model.selectedRemovableApps.count
            SBButton(n == 0 ? L("Uninstall") : L("Uninstall \(n) Apps"), kind: .primary, size: .large, icon: .trash) {
                model.askToUninstallSelected()
            }
            .disabled(n == 0 || model.isBusy)
        case .leftovers:
            let n = model.leftovers.filter { model.isSelected($0) }.count
            SBButton(n == 0 ? L("Move to Trash") : L("Move \(n) to Trash"), kind: .primary, size: .large, icon: .trash) {
                model.askToRemoveSelectedLeftovers()
            }
            .disabled(n == 0 || model.isBusy)
        case .updates:
            EmptyView()
        }
    }
}

// MARK: - Before the first scan

private struct AppsNotScanned: View {
    @Environment(\.theme) private var t
    let model: ApplicationsModel

    var body: some View {
        let scanning = model.phase.isScanning
        SummaryLine(scanning ? L("Reading apps") : L("Not scanned"), scanning
            ? L("Measuring each app with its data and asking for updates.")
            : L("A scan lists every app with its data, the unused ones, leftovers and updates."))
        Panel {
            VStack(spacing: 14) {
                if case .scanning(let what) = model.phase {
                    Spinner(size: 22)
                    Text(what).font(.sb(12.5)).foregroundStyle(t.ink3).lineLimit(1)
                } else {
                    IconTile(.window, size: 44)
                    Text("Scanning only reads. It changes nothing.").font(.sb(12.5)).foregroundStyle(t.ink3)
                    SBButton(L("Scan Applications"), kind: .accentGhost) {
                        Task { await model.scan() }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        FooterBar(L("Apps are read from /Applications and ~/Applications. Apps that are part of macOS are never offered for removal."))
    }
}

// MARK: - The list

private struct AppsListPanel: View {
    @Environment(\.theme) private var t
    @Environment(\.byteUnits) private var units
    let model: ApplicationsModel

    var body: some View {
        Panel {
            VStack(spacing: 0) {
                PanelHeader(model.panelTitle(), trailing: model.panelNote(units))
                Group {
                    switch model.tab {
                    case .all, .unused: appsTable
                    case .leftovers: leftoversTable
                    case .updates: updatesTable
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 4)
                if let note = model.report?.notes.first {
                    Hairline()
                    HStack(spacing: 8) {
                        SBIcon(.warn, size: 14).foregroundStyle(t.amber)
                        Text(note).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: All and Unused

    @ViewBuilder
    private var appsTable: some View {
        let rows = model.visibleApps
        let focused = model.inspectedApp?.id
        if rows.isEmpty {
            EmptyList(text: model.search.isEmpty
                ? (model.tab == .unused ? L("Every app was opened in the last 6 months.") : L("No apps were found."))
                : L("No app matches “\(model.search)”."))
        } else {
            SBTable(
                columns: [
                    SBColumn("", width: 0.06) { app in
                        SBCheckbox(CheckState(model.isSelected(app)), label: L("Select \(app.name)")) { model.toggle(app) }
                            .disabled(!app.isRemovable)
                            .opacity(app.isRemovable ? 1 : 0.35)
                            .help(app.protection.map { L("\($0). Sauber never removes it.") }
                                ?? (app.isRunning ? L("\(app.name) is open. Quit it to uninstall it.") : L("Select \(app.name)")))
                    },
                    SBColumn(L("App"), width: 0.42) { app in
                        AppCell(image: model.icon(for: app), letters: app.letters, tone: app.tone,
                                name: app.name, detail: "\(app.version) · \(app.vendor)")
                    },
                    SBColumn(L("Last opened"), width: 0.19) { app in
                        Num(AppsFormat.lastOpened(app.lastOpened, now: model.scanned))
                    },
                    SBColumn(L("Status"), width: 0.15) { app in
                        AppStatusPill(app: app)
                    },
                    SBColumn(L("With data"), width: 0.18, alignment: .trailing) { app in
                        Num(AppsFormat.columnSize(app.totalBytes, units), strong: app.id == focused)
                    },
                ],
                rows: rows, rowHeight: 48, selection: focused, places: { [$0.url] },
                onSelect: { model.focusedApp = $0.id })
        }
    }

    // MARK: Leftovers

    @ViewBuilder
    private var leftoversTable: some View {
        let rows = model.visibleLeftovers
        let focused = model.inspectedLeftover?.id
        if rows.isEmpty {
            EmptyList(text: model.search.isEmpty
                ? L("No leftovers. Sauber lists a folder only when it is sure no installed app uses it.")
                : L("No leftover matches “\(model.search)”."))
        } else {
            SBTable(
                columns: [
                    SBColumn("", width: 0.06) { item in
                        SBCheckbox(CheckState(model.isSelected(item)), label: L("Select \(item.id)")) { model.toggle(item) }
                    },
                    SBColumn(L("Left behind by"), width: 0.42) { item in
                        HStack(spacing: 10) {
                            IconTile(.box, size: 28)
                            TwoLine(item.name, item.id, spacing: 3.5)
                        }
                    },
                    SBColumn(L("Last changed"), width: 0.19) { item in
                        Num(item.lastChanged.map { AppsFormat.ago($0, now: model.scanned) } ?? "")
                    },
                    SBColumn(L("Where"), width: 0.15) { item in
                        Num(L("\(item.places.count) places"))
                    },
                    SBColumn(L("Size"), width: 0.18, alignment: .trailing) { item in
                        Num(Fmt.size(item.bytes, units), strong: item.id == focused)
                    },
                ],
                rows: rows, rowHeight: 48, selection: focused, places: { $0.places.map(\.url) },
                onSelect: { model.focusedLeftover = $0.id })
        }
    }

    // MARK: Updates

    @ViewBuilder
    private var updatesTable: some View {
        let rows = model.visibleUpdates
        let focused = model.inspectedApp?.id
        if rows.isEmpty {
            EmptyList(text: model.search.isEmpty
                ? L("No updates were found for the apps Sauber can ask about.")
                : L("No update matches “\(model.search)”."))
        } else {
            SBTable(
                columns: [
                    SBColumn(L("App"), width: 0.44) { app in
                        AppCell(image: model.icon(for: app), letters: app.letters, tone: app.tone,
                                name: app.name, detail: app.vendor)
                    },
                    SBColumn(L("Installed"), width: 0.18) { app in
                        Num(app.version)
                    },
                    SBColumn(L("Available"), width: 0.18) { app in
                        Num(app.update.update?.availableVersion ?? L("Not known"), strong: app.update.update != nil && app.id == focused)
                    },
                    SBColumn(L("From"), width: 0.20, alignment: .trailing) { app in
                        if let update = app.update.update {
                            Pill(update.channel.label, tone: .accent)
                        } else {
                            Pill(L("Could not check"), tone: .amber)
                        }
                    },
                ],
                rows: rows, rowHeight: 48, selection: focused, places: { [$0.url] },
                onSelect: { model.focusedUpdate = $0.id })
        }
    }
}

private struct EmptyList: View {
    @Environment(\.theme) private var t
    let text: String

    var body: some View {
        Text(text).font(.sb(12.5)).foregroundStyle(t.ink3).multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// An app's icon beside its name and a quieter second line.
private struct AppCell: View {
    let image: NSImage?
    let letters: String
    let tone: Int
    let name: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            AppIconView(image: image, letters: letters, tone: tone, size: 28)
            TwoLine(name, detail, monoDetail: false, spacing: 3.5, truncation: .tail)
        }
    }
}

/// The app's own icon, or in the demo a lettered square in one of four quiet fills.
struct AppIconView: View {
    @Environment(\.theme) private var t
    let image: NSImage?
    let letters: String
    let tone: Int
    let size: CGFloat

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            let fills = [t.keep, t.keep2, t.keep3, t.keep4]
            Text(letters)
                .font(.sb((size * 0.4).rounded(), .semibold))
                .foregroundStyle(t.ink)
                .frame(width: size, height: size)
                .background(fills[((tone % 4) + 4) % 4], in: RoundedRectangle(cornerRadius: (size * 0.24).rounded(), style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

/// The one thing worth saying about an app in the Status column.
private struct AppStatusPill: View {
    let app: InstalledApp

    var body: some View {
        // The stack keeps the column's place in the row when there is nothing to say.
        ZStack(alignment: .leading) {
            if app.protection != nil {
                Pill(L("Kept"), icon: .lock)
            } else if app.isUnused {
                Pill(L("Unused"), tone: .amber)
            } else if app.update.update != nil {
                Pill(L("Update (there is one)"), tone: .accent)
            } else if app.isRunning {
                Pill(L("Open (it is running)"))
            }
        }
    }
}

// MARK: - The inspector

private struct AppsInspector: View {
    let model: ApplicationsModel

    var body: some View {
        switch model.tab {
        case .all, .unused:
            if let app = model.inspectedApp { AppInspector(model: model, app: app) } else { EmptyInspector() }
        case .leftovers:
            if let item = model.inspectedLeftover { LeftoverInspector(model: model, item: item) } else { EmptyInspector() }
        case .updates:
            if let app = model.inspectedApp { UpdateInspector(model: model, app: app) } else { EmptyInspector() }
        }
    }
}

private struct EmptyInspector: View {
    @Environment(\.theme) private var t

    var body: some View {
        Inspector(width: 300) {
            Text("Nothing is selected.").font(.sb(12.5)).foregroundStyle(t.ink3)
        } actions: {
            EmptyView()
        }
    }
}

/// The icon, the name and one quiet line: the head of every inspector here.
private struct AppHeader: View {
    @Environment(\.theme) private var t
    let image: NSImage?
    let letters: String
    let tone: Int
    let name: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(image: image, letters: letters, tone: tone, size: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.sb(15, .semibold)).lineLimit(1)
                Text(detail).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(1).truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One app: when it was used, and what an uninstall takes.
private struct AppInspector: View {
    @Environment(\.theme) private var t
    @Environment(\.byteUnits) private var units
    @Environment(AppModel.self) private var sauber
    let model: ApplicationsModel
    let app: InstalledApp

    var body: some View {
        Inspector(width: 300) {
            AppHeader(image: model.icon(for: app), letters: app.letters, tone: app.tone, name: app.name, detail: detail)
            KeyValueList([
                (L("Last opened"), AppsFormat.monthAndYear(app.lastOpened, now: model.scanned)),
                (L("Installed"), AppsFormat.monthAndYear(app.installed, now: model.scanned, never: L("Not known"))),
            ])
            Hairline()
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(L("What goes"))
                ViewThatFits(in: .vertical) {
                    parts
                    ScrollView { parts }
                }
            }
            if let note {
                Text(note).font(.sb(12)).lineSpacing(2).foregroundStyle(t.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // An app of the administrator needs the helper tool: it is offered right here.
            if app.needsAdministrator, app.protection == nil, sauber.access.helper == .notInstalled {
                SBButton(L("Install Helper Tool"), size: .small, icon: .lock) {
                    Task { await sauber.access.installHelper() }
                }
                .disabled(sauber.access.helperIsBusy)
            }
        } actions: {
            SBButton(L("Reset"), expands: true) { model.askToReset(app) }
                .disabled(!model.canReset(app) || model.isBusy)
                .help("Moves the app's data to the Trash and keeps the app")
            SBButton(L("Uninstall"), kind: .danger, icon: .trash, expands: true) { model.askToUninstall(app) }
                .disabled(!app.isRemovable || model.isBusy)
        }
    }

    /// "10.5 · Apple · Mac App Store"
    private var detail: String {
        var bits = [app.version, app.vendor]
        if let from = app.source.label, from != app.vendor { bits.append(from) }
        return bits.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Why the buttons are off, when they are.
    private var note: String? {
        if let why = app.protection { return L("\(why). Sauber never removes it.") }
        if app.isRunning { return L("\(app.name) is open. Quit it to uninstall or reset it.") }
        if app.hasOtherCopy { return L("Another copy of \(app.name) is installed and uses the same data, so the data stays.") }
        if app.needsAdministrator {
            switch sauber.access.helper {
            case .installed?:
                return nil
            case .needsApproval?:
                return L("\(app.name) belongs to the administrator of this Mac. Sauber's helper tool moves it to the Trash once you allow the helper in System Settings, Login Items.")
            case .notInstalled?:
                return L("\(app.name) belongs to the administrator of this Mac. Sauber's helper tool moves it to the Trash for you.")
            case .unavailable?, nil:
                return L("\(app.name) belongs to the administrator of this Mac. To uninstall it, drag it to the Trash in Finder, which asks for your password.")
            }
        }
        return nil
    }

    private var parts: some View {
        VStack(spacing: 0) {
            ForEach(app.parts) { part in
                PartRow(
                    state: CheckState(part.kind == .bundle ? app.protection == nil : model.isSelected(part, of: app)),
                    enabled: model.canToggle(part, of: app) || (part.kind == .bundle && app.protection == nil),
                    title: part.title, evidence: part.evidence, places: part.paths,
                    size: part.bytes == 0 && part.blocked != nil ? L("Not read") : Fmt.size(part.bytes, units),
                    pill: pill(part), help: part.blocked ?? part.paths.map { model.context.env.display($0) }.joined(separator: "\n")
                ) {
                    model.toggle(part, of: app)
                }
            }
        }
    }

    private func pill(_ part: AppPart) -> (String, Tone, Icon?)? {
        if part.blocked != nil { return (L("Kept"), .neutral, .lock) }
        if part.isYourFiles { return (L("Your files"), .amber, nil) }
        if part.holdsData { return (L("Holds data"), .amber, nil) }
        return part.needsHelper ? (L("System"), .neutral, nil) : nil
    }
}

/// A line of "What goes": a tick, the part and where it is, and its size.
private struct PartRow: View {
    @Environment(\.theme) private var t
    let state: CheckState?
    var enabled = true
    let title: String
    let evidence: String
    let places: [URL]
    let size: String
    var pill: (String, Tone, Icon?)?
    var help = ""
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            if let state {
                SBCheckbox(state, label: L("Remove \(title)"), action: action)
                    .disabled(!enabled)
                    .opacity(enabled ? 1 : 0.35)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.sb(13, .medium)).lineLimit(1)
                PathText(evidence, places: places).font(.sbMono(11)).foregroundStyle(t.ink3).lineLimit(1).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let pill { Pill(pill.0, tone: pill.1, icon: pill.2) }
            Text(size).font(.sb(13)).foregroundStyle(t.ink2).tabular().lineLimit(1).fixedSize()
        }
        .frame(height: 42.5)
        .help(help)
        .accessibilityElement(children: .combine)
    }
}

/// Files whose app is gone: where they are and why Sauber thinks nothing uses them.
private struct LeftoverInspector: View {
    @Environment(\.theme) private var t
    @Environment(\.byteUnits) private var units
    let model: ApplicationsModel
    let item: Leftover

    var body: some View {
        Inspector(width: 300) {
            InspectorHeader(.box, name: item.name, kind: item.id)
            KeyValueList([
                (L("Last changed"), AppsFormat.monthAndYear(item.lastChanged, now: model.scanned, never: L("Not known"))),
                (L("Size"), Fmt.size(item.bytes, units)),
            ])
            Hairline()
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(L("What goes"))
                ViewThatFits(in: .vertical) {
                    places
                    ScrollView { places }
                }
            }
            NoteBlock(L("Sauber's read"), L("No app with this ID is installed or running, nothing starts it, and nothing in it has changed for two weeks or more. It goes to the Trash, so you can put it back."))
        } actions: {
            SBIconButton(.reveal, label: L("Reveal in Finder")) {
                if let first = item.places.first { model.reveal(first.url) }
            }
            SBButton(L("Move to Trash"), kind: .danger, icon: .trash, expands: true) { model.askToRemove(item) }
                .disabled(model.isBusy)
        }
    }

    private var places: some View {
        VStack(spacing: 0) {
            ForEach(item.places) { place in
                PartRow(state: nil, title: place.title, evidence: place.evidence, places: [place.url], size: Fmt.size(place.bytes, units),
                        help: place.evidence)
            }
        }
    }
}

/// A newer version, or a check that failed, and where the update is installed from.
private struct UpdateInspector: View {
    @Environment(\.theme) private var t
    let model: ApplicationsModel
    let app: InstalledApp

    var body: some View {
        Inspector(width: 300) {
            AppHeader(image: model.icon(for: app), letters: app.letters, tone: app.tone, name: app.name,
                      detail: [app.vendor, app.source.label].compactMap { $0 }.joined(separator: " · "))
            if let update = app.update.update {
                KeyValueList([
                    (L("Installed"), update.installedVersion),
                    (L("Available"), update.availableVersion),
                    (L("From"), update.channel.label),
                ])
                Hairline()
                NoteBlock(L("How to update"), how(update))
                if case .brew(let command) = update.action {
                    Text(command).font(.sbMono(11.5)).foregroundStyle(t.ink).textSelection(.enabled)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(t.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            } else if case .unknown(let why) = app.update {
                KeyValueList([(L("Installed"), app.version), (L("Available"), L("Not known"))])
                Hairline()
                NoteBlock(L("Could not check"), L("\(why). That is not the same as up to date: Sauber simply does not know. The next scan asks again."))
            }
        } actions: {
            if let update = app.update.update {
                SBButton(model.updateActionTitle(update), kind: .accentGhost, expands: true) { model.startUpdate(update) }
            } else {
                SBButton(L("Reveal"), icon: .reveal, expands: true) { model.reveal(app.url) }
            }
        }
    }

    private func how(_ update: AppUpdate) -> String {
        switch update.action {
        case .openApp:
            L("\(update.name) updates itself. Open it and it offers the new version, or choose Check for Updates in its menu.")
        case .appStore:
            L("The App Store installs this update. Sauber opens the app's page there.")
        case .brew:
            L("Homebrew installed \(update.name), so Homebrew updates it. Run this in Terminal:")
        }
    }
}
