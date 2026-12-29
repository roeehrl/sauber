import SauberCore
import SwiftUI

/// System Junk, the review pattern: the kinds on the left, the rows of the selected kind in
/// the middle, and on the right an inspector that says why a row is safe to clear and what
/// happens to it.
public struct SystemJunkScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        let model = app.systemJunk
        @Bindable var bound = model
        // A scan or a clean started from the Overview also keeps this screen's buttons still.
        let busy = model.phase.isScanning || model.isCleaning || app.phase == .scanning || app.phase == .cleaning
        let summary = summary(model)

        ScreenScaffold(SectionID.systemJunk.title, tools: {
            SBSearchField($bound.query, placeholder: L("Search junk"))
            SBButton(model.phase == .idle ? L("Scan") : L("Rescan"), icon: .refresh) {
                Task { await model.scan() }
            }
            .disabled(busy)
        }) {
            SummaryLine(summary.figure, summary.text)
            HStack(alignment: .top, spacing: 14) {
                JunkKindsColumn(model: model, units: app.units)
                JunkItemsPanel(model: model, units: app.units, busy: busy)
                JunkInspector(model: model, settings: app.settings, units: app.units, busy: busy)
            }
            .frame(maxHeight: .infinity)
            FooterBar(footerNote(model)) {
                if model.isCleaning {
                    HStack(spacing: 10) {
                        Spinner(size: 16)
                        Text("Cleaning").font(.sb(14, .semibold))
                    }
                    .padding(.horizontal, 22)
                    .frame(height: 40)
                } else {
                    SBButton(model.selectedBytes > 0 ? L("Clean \(size(model.selectedBytes))") : L("Clean"), kind: .primary, size: .large) {
                        Task { await model.clean() }
                    }
                    .disabled(busy || model.selectedBytes == 0)
                }
            }
        }
    }

    private func size(_ bytes: Int64) -> String { Fmt.size(bytes, app.units) }

    /// The figure and the sentence at the top.
    private func summary(_ model: SystemJunkModel) -> (figure: String, text: String) {
        let found = model.totals.foundBytes
        switch model.phase {
        case .idle:
            return (L("Not scanned"), L("A scan shows what logs, caches and updater leftovers take up."))
        case .scanning:
            return (size(found), L("found so far. Scanning only reads; it changes nothing."))
        case .failed(let why):
            return (size(found), why)
        case .ready:
            let kinds = model.report?.kindsFound ?? 0
            if found == 0 {
                return (size(0), L("of junk right now. Logs and caches are small or belong to apps that are open."))
            }
            return (size(found), L("in \(kinds) kinds of junk. All of it can go; apps rebuild what they need."))
        }
    }

    /// The line at the foot: what is selected, or what is going on.
    private func footerNote(_ model: SystemJunkModel) -> String {
        if model.isCleaning {
            guard let p = model.cleanProgress, p.total > 0, !p.title.isEmpty else { return L("Clearing…") }
            return L("Clearing \(p.title)… \(ByteFormat.count(min(p.done + 1, p.total))) of \(ByteFormat.count(p.total))")
        }
        switch model.phase {
        case .idle:
            return L("Scanning only reads; it changes nothing.")
        case .scanning:
            return L("You can keep working. Sauber only reads during a scan.")
        case .failed, .ready:
            break
        }
        var parts: [String] = []
        if let last = model.lastClean {
            parts.append(L("Cleared \(size(last.freedBytes)), \(last.removedItems) items."))
            if let remarks = model.lastCleanRemarks { parts.append(remarks) }
        }
        if model.selectedBytes > 0 {
            parts.append(L("\(size(model.selectedBytes)) selected in \(model.selectedKinds) kinds") + " · " + L("\(model.selectedItems) items."))
        } else if model.lastClean == nil {
            parts.append(L("Nothing is selected."))
        }
        parts.append(L("Caches of apps that are open are skipped."))
        return parts.joined(separator: Localization.gap)
    }
}

// MARK: - Left: the kinds, and what is left alone

private struct JunkKindsColumn: View {
    @Environment(\.theme) private var t
    let model: SystemJunkModel
    let units: ByteUnits

    var body: some View {
        Panel {
            // In a low window with one more note than usual the column scrolls.
            ViewThatFits(in: .vertical) {
                column
                ScrollView { column }
            }
            .frame(width: 232)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 2) {
                ForEach(SystemJunkKindID.allCases) { kind in
                    row(kind)
                }
            }
            .padding(8)
            Spacer(minLength: 0)
            Hairline()
            VStack(alignment: .leading, spacing: 0) {
                Text("Left alone")
                    .font(.sb(11, .semibold))
                    .foregroundStyle(t.ink3)
                    .frame(height: 15)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(notes) { note in
                    JunkLeftAloneRow(note: note)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
    }

    private func row(_ kind: SystemJunkKindID) -> some View {
        let found = model.report?[kind]
        let measured = model.measuredKinds.contains(kind)
        let hasRows = !(found?.cleanable.isEmpty ?? true)
        let selected = model.selectedKind == kind && !model.isSearching
        return HStack(spacing: 0) {
            SBCheckbox(model.state(of: kind), label: L("Include \(kind.title)")) { model.toggle(kind) }
                .disabled(!hasRows || model.isCleaning)
                .opacity(hasRows ? 1 : 0.45)
            Text(kind.title).font(.sb(13, .medium)).foregroundStyle(measured && !hasRows ? t.ink2 : t.ink)
                .lineLimit(1).fixedSize().padding(.leading, 10)
            Spacer(minLength: 6)
            if measured, let found {
                Text(trailing(found)).font(.sb(12)).foregroundStyle(hasRows ? t.ink2 : t.ink3).tabular().lineLimit(1)
            } else if model.phase.isScanning {
                Spinner(size: 14)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .background(selected ? t.panel2 : .clear)
        .contentShape(Rectangle())
        .hoverRow()
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture { model.select(kind) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func trailing(_ kind: SystemJunkKind) -> String {
        if !kind.cleanable.isEmpty { return SystemJunkFormat.size(kind.bytes, units: units) }
        if !kind.items.isEmpty { return L("Skipped") }
        let sealed = model.report?.unreadable.contains { $0.kind == kind.id } ?? false
        return sealed ? L("No access") : L("None")
    }

    /// The fixed notes, the Trash with its size, and anything that could not be read.
    private var notes: [SystemJunkNote] {
        var out = model.report?.leftAlone ?? []
        if out.isEmpty { out = SystemJunkRules.leftAlone }
        if let i = out.firstIndex(where: { $0.id == SystemJunkRules.trashNoteID }), let bytes = model.report?.trashBytes {
            out[i].title = bytes > 0 ? L("Trash, \(SystemJunkFormat.size(bytes, units: units))") : L("Trash, empty")
        }
        if let unreadable = model.report?.unreadable, !unreadable.isEmpty {
            out.append(SystemJunkNote(
                id: "unreadable", title: L("Could not be read"),
                detail: "\(Self.list(unreadable.map(\.name)))."
                    + (unreadable.contains { $0.kind != .thumbnailCaches } ? Localization.gap + L("Full Disk Access may be needed.") : "")))
        }
        return out
    }

    /// "A", "A and B", "A, B and C".
    private static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return L("\(names.dropLast().joined(separator: ", ")) and \(last)")
    }
}

private struct JunkLeftAloneRow: View {
    @Environment(\.theme) private var t
    let note: SystemJunkNote

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            SBIcon(.lock, size: 15).foregroundStyle(t.ink3).padding(.top, 1)
            VStack(alignment: .leading, spacing: 0) {
                Text(note.title).font(.sb(13, .medium)).foregroundStyle(t.ink2).lineLimit(1)
                    .frame(height: 17.5)
                Text(note.detail).font(.sb(11.5)).lineSpacing(1.5).foregroundStyle(t.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.75)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Middle: the rows of the selected kind

/// One row of the table, with everything its cells draw worked out beforehand.
private struct JunkRow: Identifiable, AgentNamed {
    let item: SystemJunkItem
    let state: CheckState
    let inspected: Bool
    let changed: String
    let size: String
    var id: String { item.id }
    var agentName: String { item.title }
}

private struct JunkItemsPanel: View {
    @Environment(\.theme) private var t
    let model: SystemJunkModel
    let units: ByteUnits
    let busy: Bool

    var body: some View {
        let items = model.visibleItems
        let inspectedID = model.inspected?.id
        let now = Date()
        let rows = items.map { item in
            JunkRow(
                item: item, state: CheckState(model.isSelected(item)), inspected: item.id == inspectedID,
                changed: item.isFolded ? "" : Fmt.day(item.modified, now: now), size: Fmt.size(item.bytes, units))
        }
        Panel {
            VStack(spacing: 0) {
                header(items)
                if rows.isEmpty {
                    placeholder
                } else {
                    SBTable(columns: columns, rows: rows, rowHeight: 46, selection: inspectedID, places: { $0.item.places }) { row in
                        model.inspectedID = row.id
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func header(_ items: [SystemJunkItem]) -> some View {
        Group {
            if model.isSearching {
                let bytes = items.filter(\.isCleanable).reduce(Int64(0)) { $0 + $1.bytes }
                PanelHeader(
                    L("Search results"), note: L("In all kinds"),
                    trailing: items.isEmpty ? "" : L("\(items.count) rows") + " · \(Fmt.size(bytes, units))")
            } else {
                let kind = model.report?[model.selectedKind] ?? SystemJunkKind(id: model.selectedKind)
                PanelHeader(
                    kind.title, note: kind.items.isEmpty ? nil : L("Largest first"),
                    trailing: kind.cleanable.isEmpty
                        ? "" : kind.id.counted(kind.entries) + " · " + SystemJunkFormat.size(kind.bytes, units: units))
            }
        }
    }

    private var columns: [SBColumn<JunkRow>] {
        [
            SBColumn("", width: 0.07) { row in
                if row.item.isCleanable {
                    SBCheckbox(row.state, label: L("Include \(row.item.title)")) { model.toggle(row.item) }
                        .disabled(model.isCleaning)
                } else {
                    SBIcon(.lock, size: 16).foregroundStyle(t.ink3)
                        .accessibilityLabel("Skipped: \(row.item.blocked ?? "")")
                }
            },
            SBColumn(L("Name"), width: 0.51) { row in
                if let reason = row.item.blocked {
                    JunkHeldName(name: row.item.title, reason: reason)
                } else {
                    TwoLine(row.item.title, row.item.evidence, truncation: .tail, places: row.item.places)
                }
            },
            SBColumn(L("Changed"), width: 0.21) { row in
                Num(row.changed)
            },
            SBColumn(L("Size"), width: 0.21, alignment: .trailing) { row in
                Num(row.size, strong: row.inspected && row.item.isCleanable)
            },
        ]
    }

    @ViewBuilder private var placeholder: some View {
        let kind = model.selectedKind
        if model.isSearching {
            JunkPlaceholder(title: L("No matches"), detail: L("Nothing found in any kind for “\(model.query.trimmingCharacters(in: .whitespaces))”."))
        } else if model.measuredKinds.contains(kind) {
            let sealed = model.report?.unreadable.filter { $0.kind == kind }.map(\.name) ?? []
            if sealed.isEmpty {
                JunkPlaceholder(title: L("Nothing to clear"), detail: emptyText(kind))
            } else if kind == .thumbnailCaches {
                JunkPlaceholder(
                    title: L("Could not be read"),
                    detail: L("macOS keeps the thumbnail cache closed to other apps, so Sauber cannot measure it. It is left alone."))
            } else {
                JunkPlaceholder(
                    title: L("Could not be read"),
                    detail: L("macOS did not let Sauber look at: \(sealed.joined(separator: ", ")). It is left alone. Full Disk Access may be needed."))
            }
        } else if model.phase.isScanning {
            JunkPlaceholder(busy: true, title: kind.measuring, detail: activity)
        } else {
            JunkPlaceholder(title: L("Not scanned yet"), detail: L("Scanning only reads. Nothing is removed until you choose Clean.")) {
                SBButton(L("Scan System Junk"), kind: .accentGhost) { Task { await model.scan() } }
                    .disabled(busy)
            }
        }
    }

    private var activity: String {
        if case .scanning(let what) = model.phase { return what }
        return ""
    }

    private func emptyText(_ kind: SystemJunkKindID) -> String {
        switch kind {
        case .logs: L("No logs in ~/Library/Logs.")
        case .appCaches: L("No app caches that can be emptied right now.")
        case .updaterLeftovers: L("No updater has left files behind.")
        case .browserCaches: L("No browser caches were found.")
        case .thumbnailCaches: L("The thumbnail cache is empty.")
        }
    }
}

/// A row that is skipped for now: its name, and the reason where the path would be.
private struct JunkHeldName: View {
    @Environment(\.theme) private var t
    let name: String
    let reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.sb(12.5, .medium)).foregroundStyle(t.ink2).lineLimit(1).truncationMode(.middle)
            Text(reason).font(.sb(11.5)).foregroundStyle(t.amber).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What a panel shows when it has no rows.
private struct JunkPlaceholder<Action: View>: View {
    @Environment(\.theme) private var t
    let busy: Bool
    let title: String
    let detail: String
    let action: Action

    init(busy: Bool = false, title: String, detail: String, @ViewBuilder action: () -> Action) {
        self.busy = busy
        self.title = title
        self.detail = detail
        self.action = action()
    }

    var body: some View {
        VStack(spacing: 8) {
            if busy { Spinner(size: 18).padding(.bottom, 2) }
            Text(title).font(.sb(13.5, .semibold)).foregroundStyle(t.ink)
            if !detail.isEmpty {
                Text(detail).font(.sb(12)).foregroundStyle(t.ink3).multilineTextAlignment(.center)
                    .lineLimit(3).truncationMode(.middle)
            }
            action.padding(.top, 6)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension JunkPlaceholder where Action == EmptyView {
    init(busy: Bool = false, title: String, detail: String) {
        self.init(busy: busy, title: title, detail: detail, action: { EmptyView() })
    }
}

// MARK: - Right: the inspector

private struct JunkInspector: View {
    @Environment(\.theme) private var t
    let model: SystemJunkModel
    let settings: SettingsModel
    let units: ByteUnits
    let busy: Bool

    var body: some View {
        let item = model.inspected
        Inspector {
            if let item {
                InspectorHeader(icon(item.kind), name: item.title, kind: item.what, path: path(item), places: item.places)
                KeyValueList(facts(item))
                Hairline()
                if item.blocked == SystemJunkItem.holdsProfile {
                    NoteBlock(L("Left alone"), L("A tool keeps a browser profile in this folder, with the cookies and sign-ins of the sites it was used on. Nothing brings those back, so Sauber does not remove it."))
                } else if item.isNotJunk {
                    NoteBlock(L("Left alone"), L("Someone checked out a source code repository in this folder. It may hold work that exists nowhere else, so Sauber does not remove it."))
                } else {
                    if let reason = item.blocked {
                        NoteBlock(L("Skipped for now"), L("\(reason). Sauber leaves it alone until that changes; scan again afterwards."))
                    }
                    NoteBlock(L("Why it is safe"), item.why)
                    NoteBlock(L("What happens"), item.whatHappens(cachesGoTo: settings.value.cacheRemoval))
                }
            } else {
                Text(model.phase == .idle ? L("Scan to see what can go.") : L("Select a row to see why it is safe to clear and what happens to it."))
                    .font(.sb(12.5)).lineSpacing(2.5).foregroundStyle(t.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } actions: {
            SBButton(L("Reveal"), icon: .reveal, expands: true) {
                if let item { model.reveal(item) }
            }
            .disabled(item.map { !model.canReveal($0) } ?? true)
            SBButton(L("Exclude"), expands: true) {
                if let item { model.exclude(item, settings: settings) }
            }
            .disabled(busy || !(item?.canBeExcluded ?? false))
            .help("Adds this to the exclusions in Settings, so scans skip it")
        }
    }

    private func icon(_ kind: SystemJunkKindID) -> Icon {
        switch kind {
        case .logs: .doc
        case .appCaches: .box
        case .updaterLeftovers: .download
        case .browserCaches: .globe
        case .thumbnailCaches: .photo
        }
    }

    /// The places the row stands for, one per line. A folded row and a helper row say it
    /// in words instead.
    private func path(_ item: SystemJunkItem) -> String {
        if item.isFolded || item.source == .helper || item.places.isEmpty { return item.evidence }
        return item.places.map { model.context.env.display($0) }.joined(separator: "\n")
    }

    private func facts(_ item: SystemJunkItem) -> [(String, String)] {
        let now = Date()
        var out = [(L("Size"), Fmt.size(item.bytes, units))]
        if item.source == .helper {
            out.append((L("Measured by"), L("Helper tool")))
            return out
        }
        out.append((L("Files"), ByteFormat.count(item.files)))
        if item.source == .command { out.append((L("Cleared with"), item.evidence)) }
        out.append((L("Newest"), item.modified == nil ? L("Unknown") : Fmt.dayAndTime(item.modified, now: now)))
        out.append((L("Oldest"), item.oldest == nil ? L("Unknown") : Fmt.day(item.oldest, now: now)))
        return out
    }
}
