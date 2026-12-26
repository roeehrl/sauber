import AppKit
import SauberCore
import SwiftUI

/// What opens from Sauber's icon in the menu bar: the disk as a small tile map, what the
/// last scan found, three live figures, and the few things that want attention.
public struct MenuBarPopover: View {
    @Environment(AppModel.self) private var app

    public static let width: CGFloat = 344
    /// Space between the popover's edge and what is in it: 16 points and the hairline the
    /// edge is drawn with.
    static let inset: CGFloat = 17
    /// The width left for the content.
    static let contentWidth: CGFloat = width - 2 * inset

    /// The question the popover opens on, if any. Only for previews and screenshots: in
    /// the app a question appears when its button is pressed.
    private let opensAsking: MenuBarQuestion?

    public init() {
        opensAsking = nil
    }

    init(asking: MenuBarQuestion?) {
        opensAsking = asking
    }

    public var body: some View {
        Themed(appearance: app.settings.value.appearance) {
            PopoverContent(asking: opensAsking)
        }
        .environment(\.byteUnits, app.settings.value.units)
    }
}

/// Something the popover asks about before it does it.
enum MenuBarQuestion: Equatable {
    /// "Clean 183.3 GB?"
    case clean
    /// "Delete 37 items?"
    case emptyTrash
}

private struct PopoverContent: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    @Environment(\.openWindow) private var openWindow
    @State private var asking: MenuBarQuestion?

    init(asking: MenuBarQuestion? = nil) {
        _asking = State(initialValue: asking)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            head
            if AgentBar.isNeeded(app.agents) { AgentBar(isCompact: true) }
            map
            if app.phase != .ready {
                result
                Hairline()
                if app.settings.value.menuBarLiveFigures {
                    live
                    Hairline()
                }
                if hasNotices {
                    notices
                    Hairline()
                }
            } else {
                // Before the first scan there is only the disk and the way to scan it.
                Hairline()
            }
            footer
        }
        .padding(MenuBarPopover.inset)
        .frame(width: MenuBarPopover.width, alignment: .leading)
        .background(WindowVisibility { visible in
            if visible {
                // The demo's disk is made up: there is nothing to read again.
                if !app.context.isDemo { app.refreshVolume() }
                app.stats.start()
            } else {
                app.stats.stop()
                asking = nil
            }
        })
        .onAppear { app.stats.start() }
        .onDisappear { app.stats.stop() }
        .onChange(of: app.phase) {
            asking = nil
            // A clean moves the user's own files to the Trash: what it holds has changed.
            if app.phase == .done { Task { await app.stats.refreshTrash() } }
        }
        // A question names a size. When the size changes under it, the question is taken
        // back, so that what is agreed to is always what was read.
        .onChange(of: app.safeBytes) { if asking == .clean { asking = nil } }
        .onChange(of: app.selectedRowsHoldingData.map(\.id)) { if asking == .clean { asking = nil } }
        .onChange(of: app.stats.trash) { if asking == .emptyTrash { asking = nil } }
    }

    // MARK: - The disk

    private var head: some View {
        let v = app.volume
        return HStack(spacing: 10) {
            AppMark(size: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text(v.name).font(.sb(13.5, .semibold)).frame(height: 18.2, alignment: .leading)
                Text("\(size(v.freeBytes)) free of \(size(v.totalBytes))")
                    .font(.sb(12)).foregroundStyle(t.ink2).tabular().frame(height: 16.2, alignment: .leading)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// Gigabytes one tile stands for on this disk.
    private var tileStep: Int {
        MenuBarTiles.gigabytesPerTile(totalBytes: app.volume.totalBytes, units: app.units)
    }

    /// The disk's parts in the order they are drawn, with what a screen reader says for each
    /// when it is given the part's whole gigabytes.
    private var parts: [(bytes: Int64, kind: TileKind, said: (String) -> String)] {
        let v = app.volume
        switch app.phase {
        case .ready:
            return [(v.usedBytes, .keep, { L("\($0) GB in use") }), (v.freeBytes, .free, { L("\($0) GB free") })]
        case .scanning:
            // The same picture as the main window draws while it scans: what has been
            // looked at, what of it can go, and what is still to come.
            let found = app.foundSoFar
            let examined = Int64(Double(v.usedBytes) * app.scanProgress)
            return [
                (max(examined - found, 0), .keep, { L("\($0) GB examined") }), (found, .safe, { L("\($0) GB clearable so far") }),
                (max(v.usedBytes - max(examined, found), 0), .pending, { L("\($0) GB still to scan") }),
                (v.freeBytes, .free, { L("\($0) GB free") }),
            ]
        case .results, .cleaning:
            return [
                (app.keepBytes, .keep, { L("\($0) GB to keep") }), (app.reviewBytes, .review, { L("\($0) GB worth a look") }),
                (app.safeBytes, .safe, { L("\($0) GB safe to clear") }), (v.freeBytes, .free, { L("\($0) GB free") }),
            ]
        case .done:
            // What is in the Trash is not free yet, so it is not drawn as cleared space.
            let freed = min(max((app.cleanSummary?.freedBytes ?? 0) - app.trashedBytes, 0), v.freeBytes)
            let ago = Fmt.ago(app.lastClean)
            return [
                (max(v.usedBytes - app.reviewBytes, 0), .keep, { L("\($0) GB to keep") }),
                (app.reviewBytes, .review, { L("\($0) GB worth a look") }),
                (freed, .freed, { L("\($0) GB cleared \(ago)") }), (v.freeBytes - freed, .free, { L("\($0) GB free before") }),
            ]
        }
    }

    /// A tile's side as a share of the distance from one tile to the next.
    private static let tileRatio: CGFloat = 8.4 / 10.6

    private var map: some View {
        let parts = parts
        let total = MenuBarTiles.tiles(totalBytes: app.volume.totalBytes, units: app.units)
        let counts = TileLayout.tiles(for: parts.map { Double($0.bytes) }, total: total)
        let segments = zip(counts, parts).map { TileSegment($0, $1.kind) }
        // Tiles are as big as in the design until there are too many columns for the
        // width. Then the map takes the whole width and the tiles shrink.
        let columns = CGFloat(TileLayout.columns(total: total, rows: MenuBarTiles.rows))
        let width = min(columns * 10.6 - 2.2, MenuBarPopover.contentWidth)
        // The height that goes with that width. It is set, not left to the layout: a map
        // that may shrink is the first thing squeezed when the popover is short of room.
        let pitch = width / (columns - (1 - Self.tileRatio))
        let height = pitch * (CGFloat(MenuBarTiles.rows) - (1 - Self.tileRatio))
        let words = parts.filter { $0.bytes > 0 }
            .map { $0.said(String(ByteFormat.wholeGigabytes($0.bytes, units: app.units))) }
            .joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 8) {
            TileMap(
                segments, rows: MenuBarTiles.rows, tileRatio: Self.tileRatio, cornerRatio: 2.2 / 8.4,
                label: L("Disk map of \(app.volume.name), 1 tile is \(tileStep) GB: \(words)"))
                .frame(width: width, height: height)
            HStack {
                Text(scanLine)
                Spacer(minLength: 0)
                Text("1 tile = \(tileStep) GB")
            }
            .font(.sb(11.5)).foregroundStyle(t.ink3).lineLimit(1)
            .frame(height: 15.5)
        }
    }

    private var scanLine: String {
        switch app.phase {
        case .ready: app.scheduledScan.map { L("Weekly scan \(Fmt.ago($0.result.date))") } ?? L("Not scanned yet")
        case .scanning: L("Scanning")
        case .results, .cleaning: L("Scanned \(Fmt.ago(app.lastScan))")
        case .done: L("Cleaned \(Fmt.ago(app.lastClean))")
        }
    }

    // MARK: - What the scan found

    @ViewBuilder private var result: some View {
        switch app.phase {
        case .ready:
            EmptyView()
        case .scanning:
            figureRow(size(app.foundSoFar), L("found so far")) {
                HStack(spacing: 8) {
                    Spinner(size: 16)
                    Text("\(Int((app.scanProgress * 100).rounded()))%").font(.sb(13, .semibold)).tabular()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Scan progress")
                .accessibilityValue("\(Int((app.scanProgress * 100).rounded())) percent")
            }
        case .results:
            if asking == .clean {
                cleanQuestion
            } else if app.safeBytes > 0 {
                figureRow(size(app.safeBytes), L("safe to clear")) {
                    SBButton(L("Review")) { open(.overview) }
                    SBButton(L("Clean"), kind: .primary) { asking = .clean }
                        .disabled(!app.canClean)
                }
            } else {
                figureRow(L("Nothing to clear"), app.reviewBytes > 0 ? L("\(size(app.reviewBytes)) is worth a look") : L("This disk is tidy"), small: true) {
                    SBButton(L("Review")) { open(.overview) }
                }
            }
        case .cleaning:
            figureRow(size(app.safeBytes), L("being cleared")) {
                BusyLabel(text: L("Cleaning"))
            }
        case .done:
            VStack(alignment: .leading, spacing: 6) {
                figureRow(size(app.cleanSummary?.freedBytes ?? 0), app.trashedBytes > 0 ? L("cleared, some of it to the Trash") : L("cleared")) {
                    SBButton(L("Details")) { open(.overview) }
                }
                if let remarks = app.cleanSummary?.remarks {
                    Text(remarks).font(.sb(12)).foregroundStyle(t.ink2).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// A figure with a line under it on the left, and what can be done about it on the right.
    private func figureRow<Trailing: View>(
        _ figure: String, _ caption: String, small: Bool = false, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(figure).font(.sb(small ? 15 : 22, .semibold)).kerning(small ? -0.15 : -0.55).tabular()
                    .frame(height: 25.5, alignment: .leading)
                Text(caption).font(.sb(12)).foregroundStyle(t.ink2).frame(height: 16, alignment: .leading)
            }
            .lineLimit(1)
            .layoutPriority(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            trailing()
        }
    }

    /// Asked before anything is removed. It names the size and the rows that hold data, and
    /// the button that removes is not where the first button was, so a double click cannot
    /// confirm by accident.
    private var cleanQuestion: some View {
        let amount = size(app.safeBytes)
        let holdsData = !app.selectedRowsHoldingData.isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(holdsData ? AppModel.dataQuestion : L("Clean \(amount)?")).font(.sb(13.5, .semibold))
                Text(holdsData ? app.dataWarning : app.cleanConsequence)
                    .font(.sb(12)).foregroundStyle(t.ink2).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                SBButton(L("Clean \(amount)"), kind: holdsData ? .danger : .primary) {
                    asking = nil
                    Task { await app.cleanSelected(includingData: holdsData) }
                }
                .disabled(!app.canClean)
                SBButton(L("Cancel")) { asking = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Live figures

    private var live: some View {
        let f = app.stats.figures
        return HStack(alignment: .top, spacing: 14) {
            LiveCell(
                label: L("Processor"), value: StatsFormat.percent(f.processor), detail: StatsFormat.idle(f.processor),
                fraction: f.processor?.busy ?? 0)
            LiveCell(
                label: L("Memory"), value: StatsFormat.memoryUsed(f.memory), detail: StatsFormat.memoryInstalled(f.memory),
                fraction: f.memory?.fraction ?? 0)
            LiveCell(
                label: L("Network"), value: StatsFormat.networkValue(f.network), detail: StatsFormat.networkDetail(f.network),
                fraction: f.networkFraction)
        }
    }

    // MARK: - Notices

    /// New startup items: how many, and their names where the Startup model gives them.
    private var startupNotice: (title: String, detail: String)? {
        guard app.startup.phase == .ready else { return nil }
        let names = ((app.startup as Any) as? any NewStartupItemsNaming)?.newStartupItemNames
        guard let count = names?.count ?? Self.count(in: app.startup.attention?.text, of: "new"), count > 0 else { return nil }
        let detail: String
        if let names, !names.isEmpty {
            detail = names.joined(separator: ", ")
        } else if app.context.isDemo {
            detail = "Free Video Converter, Pixelbarn Helper"
        } else {
            detail = app.startup.headline.isEmpty ? L("Since the last scan") : app.startup.headline
        }
        return (L("\(count) new startup items"), detail)
    }

    /// A newer Sauber that is waiting to be installed.
    private var updateNotice: (title: String, detail: String)? {
        guard app.edition.has(.updater), case .available(let version) = app.updates.notice else { return nil }
        let described = ((app.updates as Any) as? any WaitingUpdateDescribing)?.waitingUpdateDetail
        let detail = described ?? (app.context.isDemo ? L("Released 23 Dec, 18 MB") : L("Install it from Settings"))
        return (L("Sauber \(version) is available"), detail)
    }

    /// The Trash, when there is something in it or it could not be emptied.
    private var trashNotice: TrashStatus? {
        guard let trash = app.stats.trash, !trash.isEmpty || app.stats.trashProblem != nil else { return nil }
        return trash
    }

    private var hasNotices: Bool {
        startupNotice != nil || trashNotice != nil || updateNotice != nil
    }

    private var notices: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let n = startupNotice {
                NoticeRow(icon: .power, tone: .amber, title: n.title, detail: n.detail) {
                    SBButton(L("Look"), size: .small) { open(.startup) }
                }
            }
            if let trash = trashNotice {
                trashRow(trash)
            }
            if let n = updateNotice {
                NoticeRow(icon: .download, tone: .accent, title: n.title, detail: n.detail) {
                    SBButton(L("Update…"), size: .small) { openSettings(.updates) }
                }
            }
        }
    }

    @ViewBuilder private func trashRow(_ trash: TrashStatus) -> some View {
        if app.stats.isEmptyingTrash {
            NoticeRow(icon: .trash, tone: .neutral, title: trash.title(units: app.units), detail: L("Deleting what is in it")) {
                BusyLabel(text: L("Emptying"))
            }
        } else if asking == .emptyTrash {
            // Emptying the Trash cannot be undone, so it asks first and says how much goes.
            NoticeRow(
                icon: .trash, tone: .red, title: L("Delete \(trash.items) items?"),
                detail: L("\(trash.size(units: app.units)), for good")
            ) {
                SBButton(L("Empty"), kind: .danger, size: .small) {
                    asking = nil
                    // What is deleted is what this question named. If the Trash holds
                    // something else by now, nothing is deleted and the row says so.
                    Task { await app.stats.emptyTrash(confirmed: trash) }
                }
                .disabled(!app.canEmptyTrash)
                SBButton(L("Cancel"), size: .small) { asking = nil }
                    .keyboardShortcut(.cancelAction)
            }
        } else {
            NoticeRow(
                icon: .trash, tone: .neutral, title: trash.title(units: app.units),
                detail: app.stats.trashProblem ?? trash.detail(now: app.context.env.now())
            ) {
                if !trash.isEmpty {
                    // A clean moves the user's own files to the Trash. It is not emptied
                    // under a clean that is still running.
                    SBButton(L("Empty"), size: .small) { asking = .emptyTrash }
                        .disabled(!app.canEmptyTrash)
                }
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if app.phase == .scanning {
                SBButton(L("Stop"), icon: .stop) { app.stopScan() }
            } else {
                SBButton(L("Scan Now"), icon: .refresh) {
                    asking = nil
                    app.startScan()
                }
                .disabled(app.phase == .cleaning)
            }
            Spacer(minLength: 0)
            SBButton(L("Open Sauber"), kind: .ghost) { open(nil) }
            SBIconButton(.gear, label: L("Settings")) { openSettings(.general) }
        }
    }

    // MARK: - Helpers

    /// A size in the units Settings asks for: "183.3 GB".
    private func size(_ bytes: Int64) -> String {
        Fmt.size(bytes, app.units)
    }

    /// Brings the main window to the front, on a section if one is given.
    private func open(_ section: SectionID?) {
        if let section { app.selection = section }
        openWindow(id: "main")
        NSApp.activate()
    }

    /// Opens the Settings window on a tab. The app hands `app.openSettings` over when its
    /// main window opens. The popover can be used before that (Sauber opened at login with
    /// its window closed), so it opens the window itself as well. There is only one
    /// Settings window: asking for it twice shows it once.
    private func openSettings(_ tab: SettingsTab) {
        app.settingsTab = tab
        app.openSettings(tab)
        openWindow(id: "settings")
        NSApp.activate()
    }

    /// The number in a flag such as "2 new" or "2 new items", or nil if the flag says
    /// something else.
    static func count(in text: String?, of word: String) -> Int? {
        guard let text else { return nil }
        let words = text.split(separator: " ")
        guard words.count >= 2, words[1].lowercased() == word, let n = Int(words[0]), n >= 0 else { return nil }
        return n
    }
}
