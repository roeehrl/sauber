import AppKit
import SauberCore
import SwiftUI

/// Startup Items: what opens at login and what runs in the background, each with a switch,
/// and an inspector that says what the selected item runs and what Sauber makes of it.
public struct StartupScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    private var footnote: String {
        app.startup.canChange
            ? L("Turning an item off keeps the app installed. It only stops starting on its own.")
            : L("To turn an item off, use Login Items in System Settings. The app stays installed.")
    }

    public var body: some View {
        @Bindable var model = app.startup
        ScreenScaffold(SectionID.startup.title, tools: {
            SBSearchField($model.query, placeholder: L("Search items"), width: 180)
        }) {
            if let report = model.report {
                SummaryLine(report.figure, report.summary)
                HStack(alignment: .top, spacing: 14) {
                    StartupLists(model: model, report: report)
                    StartupInspector(model: model, report: report)
                }
                .frame(maxHeight: .infinity)
                FooterBar(model.notice ?? footnote)
            } else {
                StartupNotScanned(model: model)
                FooterBar(footnote)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.appBecameActive()
        }
        .alert(
            model.pendingRemoval.map { L("Move \(($0.displayPath as NSString).lastPathComponent) to the Trash?") }
                ?? L("Move this item to the Trash?"),
            isPresented: Binding(get: { model.pendingRemoval != nil }, set: { if !$0 { model.pendingRemoval = nil } }),
            presenting: model.pendingRemoval
        ) { item in
            Button("Move to Trash", role: .destructive) {
                Task { await model.remove(item) }
            }
            Button("Cancel", role: .cancel) { model.pendingRemoval = nil }
        } message: { item in
            Text("\(item.name) is stopped first. What it runs stays where it is, and the file can be put back from the Trash.")
        }
    }
}

// MARK: - Before the first scan

private struct StartupNotScanned: View {
    @Environment(\.theme) private var t
    let model: StartupModel

    var body: some View {
        SummaryLine(L("Startup items"), L("have not been looked at yet. Looking only reads; it changes nothing."))
        Panel {
            VStack(spacing: 14) {
                if case .scanning(let what) = model.phase {
                    Spinner(size: 20)
                    Text(what.isEmpty ? L("Looking at what starts on its own") : what)
                        .font(.sb(12.5)).foregroundStyle(t.ink2)
                } else {
                    IconTile(.power, size: 36)
                    Text("See what opens at login and what runs in the background.")
                        .font(.sb(12.5)).foregroundStyle(t.ink2)
                    SBButton(L("Look for Startup Items"), kind: .glass, icon: .search) {
                        Task { await model.scan() }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - The two lists

/// One panel with both tables. Each table shows whole rows only: what does not fit is
/// counted in the heading ("10 items · 4 more below") and reached by scrolling.
private struct StartupLists: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    let model: StartupModel
    let report: StartupReport

    /// A row and the hairline under it.
    private static let pitch: CGFloat = 44
    private static let tableHead: CGFloat = 33
    private static let panelHead: CGFloat = 46
    /// The gap and the hairline between the two lists.
    private static let divider: CGFloat = 5
    private static let bottomPadding: CGFloat = 4

    var body: some View {
        let login = model.loginItems
        let background = model.backgroundItems
        Panel {
            GeometryReader { geo in
                let rows = Self.rows(height: geo.size.height, login: login.count, background: background.count)
                VStack(spacing: 0) {
                    PanelHeader(
                        L("Opens at login"), note: report.notes.first { $0.hasPrefix("Login items: ") },
                        trailing: !report.loginItemsRead && login.isEmpty ? L("Not read") : count(login.count, shown: rows.login))
                    if login.isEmpty {
                        loginPlaceholder
                    } else {
                        table(login, rows: rows.login)
                    }
                    Hairline().padding(.top, 4)
                    PanelHeader(
                        L("Runs in the background"), note: backgroundNote,
                        trailing: count(background.count, shown: rows.background))
                    if background.isEmpty {
                        placeholder(model.isSearching ? L("No background item matches the search.") : L("Nothing runs in the background."))
                    } else {
                        table(background, rows: rows.background)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// How many whole rows each table gets in a panel of this height. Login items come
    /// first, but always leave room for a few background rows.
    static func rows(height: CGFloat, login: Int, background: Int) -> (login: Int, background: Int) {
        let loginHead = login > 0 ? tableHead : pitch
        let backgroundHead = background > 0 ? tableHead : pitch
        let fixed = panelHead + loginHead + divider + panelHead + backgroundHead + bottomPadding
        let total = max(Int(((height - fixed) / pitch).rounded(.down)), 2)
        let loginRows = min(login, max(total - min(background, 3), 1))
        let backgroundRows = min(background, max(total - loginRows, 1))
        return (loginRows, backgroundRows)
    }

    private func count(_ count: Int, shown: Int) -> String {
        let items = L("\(count) items")
        return count > shown ? items + " · " + L("\(count - shown) more below") : items
    }

    /// What the scan could not look at, apart from login items, which have their own line.
    private var backgroundNote: String? {
        report.notes.first { !$0.hasPrefix("Login items") }
    }

    @ViewBuilder private var loginPlaceholder: some View {
        if model.isSearching {
            placeholder(L("No login item matches the search."))
        } else if report.loginItemsRead {
            placeholder(L("Nothing opens at login."))
        } else if !model.canChange {
            placeholder(L("macOS keeps the list of login items from apps of the App Store. Launch agents and daemons are below."))
        } else {
            HStack(spacing: 8) {
                Text("Login items could not be read. Sauber's helper tool reads them; it is installed in Maintenance.")
                    .font(.sb(12.5)).foregroundStyle(t.ink3).lineLimit(2)
                Spacer(minLength: 0)
                SBRowLink(L("Maintenance")) { app.selection = .maintenance }
            }
            .padding(.horizontal, 14)
            .frame(height: Self.pitch)
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text).font(.sb(12.5)).foregroundStyle(t.ink3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .frame(height: Self.pitch)
    }

    private func table(_ items: [StartupItem], rows: Int) -> some View {
        let scrolls = items.count > rows
        return SBTable(
            columns: columns, rows: items, rowHeight: Self.pitch, selection: model.selectedItem?.id,
            scrolls: scrolls, onSelect: { model.select($0) }
        )
        .frame(height: Self.tableHead + CGFloat(rows) * Self.pitch)
        .padding(.horizontal, 4)
    }

    private var columns: [SBColumn<StartupItem>] {
        let showsAppIcons = !model.context.isDemo
        let now = report.scannedAt
        return [
            SBColumn(L("Item"), width: 0.43) { item in
                HStack(spacing: 10) {
                    StartupIcon(item: item, size: 28, showsAppIcon: showsAppIcons)
                    // Long names are cut in the middle: what tells two apart is often at the end.
                    TwoLine(item.name, item.vendor, monoDetail: false, spacing: 3.5)
                }
            },
            SBColumn(L("Kind"), width: 0.28) { item in
                HStack(spacing: 8) {
                    Num(item.kind.title)
                    if item.isNew { Pill(L("New"), tone: .amber) }
                }
            },
            SBColumn(L("Added"), width: 0.15) { item in
                Num(StartupText.added(item.added, now: now))
            },
            SBColumn(L("Allowed"), width: 0.14, alignment: .trailing) { item in
                StartupSwitch(model: model, item: item)
            },
        ]
    }
}

/// The switch in the "Allowed" column. Apple's items and Sauber's own show a lock instead.
private struct StartupSwitch: View {
    @Environment(\.theme) private var t
    let model: StartupModel
    let item: StartupItem

    var body: some View {
        if item.control == .locked || !model.canChange {
            SBIcon(.lock, size: 15)
                .foregroundStyle(t.ink3)
                .frame(width: 36, height: 22)
                .help(model.canChange ? L("Sauber leaves this item alone") : L("The App Store edition of Sauber shows startup items and cannot change them"))
                .accessibilityLabel("\(item.name) cannot be changed")
        } else {
            SBSwitch(
                Binding(
                    get: { item.isOn },
                    set: { on in Task { await model.setEnabled(item, on) } }),
                label: L("Allow \(item.name)")
            )
            .disabled(model.busyID != nil)
            .opacity(model.busyID == item.id ? 0.5 : 1)
        }
    }
}

/// The app's own icon where the item has an app, otherwise two letters on a neutral tile.
private struct StartupIcon: View {
    @Environment(\.theme) private var t
    let item: StartupItem
    let size: CGFloat
    let showsAppIcon: Bool

    var body: some View {
        if showsAppIcon, let path = item.appPath, let image = StartupIconCache.icon(for: path) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            let fills = [t.keep, t.keep2, t.keep3, t.keep4]
            Text(item.monogram)
                .font(.sb((size * 0.4).rounded(), .semibold))
                .foregroundStyle(t.ink)
                .lineLimit(1)
                .frame(width: size, height: size)
                .background(
                    fills[((item.tone % 4) + 4) % 4],
                    in: RoundedRectangle(cornerRadius: (size * 0.24).rounded(), style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

/// App icons, read once per app.
private enum StartupIconCache {
    private static var icons: [String: NSImage] = [:]

    static func icon(for appPath: String) -> NSImage? {
        if let cached = icons[appPath] { return cached }
        guard FileManager.default.fileExists(atPath: appPath) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: appPath)
        icons[appPath] = image
        return image
    }
}

// MARK: - The inspector

private struct StartupInspector: View {
    @Environment(\.theme) private var t
    let model: StartupModel
    let report: StartupReport

    var body: some View {
        if let item = model.selectedItem {
            let look = Self.look(item)
            Inspector(width: 300) {
                InspectorHeader(
                    look.icon, name: item.name,
                    kind: "\(item.kind.title) · \(item.runsCommand ? L("command") : item.signing.word)",
                    path: item.displayPath, tone: look.tone)
                StartupFacts(item: item, now: report.scannedAt)
                Hairline()
                NoteBlock(L("Sauber's read"), item.read)
                if model.ldManager != nil, LDManager.link(to: item) != nil {
                    SBButton(L("Open in LD Manager"), kind: .glass, icon: .sliders, expands: true) { model.openInLDManager(item) }
                        .help("Edit this job, read its log and see why it fails")
                } else if model.suggestsLDManager(for: item) {
                    LDManagerHint(model: model)
                }
            } actions: {
                SBButton(L("Reveal"), kind: .glass, icon: .reveal, expands: true) { model.reveal(item) }
                if item.canRemove, model.canChange {
                    SBButton(L("Remove"), kind: .danger, icon: .trash, expands: true) { model.askToRemove(item) }
                        .disabled(model.busyID != nil)
                } else if item.control == .systemSettings || !model.canChange {
                    SBButton(L("Login Items"), kind: .glass, icon: .gear, expands: true) { model.openLoginItemsSettings() }
                }
            }
        } else {
            Inspector(width: 300) {
                Text(model.isSearching ? L("No item matches the search.") : L("Nothing starts on its own."))
                    .font(.sb(12.5)).foregroundStyle(t.ink3)
            } actions: {
                EmptyView()
            }
        }
    }

    /// The icon at the head of the inspector. Amber means "look at this": the program is
    /// unsigned, changed or gone, and Sauber does not know where it came from.
    private static func look(_ item: StartupItem) -> (icon: Icon, tone: Tone) {
        if item.control == .locked { return (.lock, .neutral) }
        let recognised = item.kind != .loginItem && KnownStartupOrigin.matching(item.label) != nil
        if item.runsCommand, !recognised { return (.terminal, .amber) }
        switch item.signing {
        case .unsigned, .adHoc, .broken, .missing:
            if !recognised { return (.warn, .amber) }
        case .apple, .developer, .unknown:
            break
        }
        return (item.kind == .loginItem ? .app : .gear, .neutral)
    }
}

/// One quiet line for people who do not have LD Manager, under a job it could explain. It
/// can be closed for good.
private struct LDManagerHint: View {
    @Environment(\.theme) private var t
    let model: StartupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Hairline()
            HStack(alignment: .top, spacing: 8) {
                Text("To edit this job or find out why it fails, there is LD Manager. It is free and by the maker of Sauber.")
                    .font(.sb(12)).lineSpacing(2).foregroundStyle(t.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { model.hideLDManagerHint() } label: {
                    SBIcon(.close, size: 10, weight: .semibold).foregroundStyle(t.ink3).frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Do not suggest this again")
                .accessibilityLabel("Do not suggest LD Manager again")
            }
            SBButton(L("Get LD Manager"), icon: .reveal) { model.getLDManager() }
        }
    }
}

/// The facts about the selected item: label and value pairs, with the command in the
/// fixed-width font.
private struct StartupFacts: View {
    @Environment(\.theme) private var t
    let item: StartupItem
    let now: Date

    var body: some View {
        VStack(spacing: 0) {
            row(L("Runs")) {
                Text(item.runs.isEmpty ? L("Not readable") : item.runs)
                    .font(.sbMono(11)).foregroundStyle(t.ink)
                    .lineLimit(4).truncationMode(.middle)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
            row(L("When")) { value(item.when) }
            row(L("Added")) { value(StartupText.addedInFull(item.added)) }
            row(L("Signed by")) { value(item.runsCommand ? L("No file to check") : item.signing.signedBy) }
            if let state = StartupText.state(item, now: now) {
                row(state.label) { value(state.value) }
            }
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).foregroundStyle(t.ink).tabular().multilineTextAlignment(.trailing)
    }

    private func row<Value: View>(_ label: String, @ViewBuilder _ value: () -> Value) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(t.ink3).lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            value()
        }
        .font(.sb(12))
        .frame(minHeight: 26)
    }
}
