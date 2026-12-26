import AppKit
import QuickLook
import SauberCore
import SwiftUI

/// Duplicates: sets of identical files and of photos that look alike. The table lists the
/// sets; the inspector lists the copies of the selected one and which of them stays.
public struct DuplicatesScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    /// The copy Quick Look is showing.
    @State private var quickLook: URL?

    public init() {}

    public var body: some View {
        let model = app.duplicates
        @Bindable var tabs = model
        ScreenScaffold(SectionID.duplicates.title, tools: {
            if model.report != nil {
                SBSegmented([
                    SBSegment(DuplicatesModel.Tab.exact, L("Exact copies"), count: ByteFormat.count(model.exactSets.count)),
                    SBSegment(DuplicatesModel.Tab.similar, L("Similar photos"), count: ByteFormat.count(model.similarSets.count)),
                ], selection: $tabs.tab, label: L("Kind of match"))
                    .disabled(model.isCleaning)
            }
            if model.phase.isScanning {
                SBButton(L("Stop"), icon: .stop) { model.stopScan() }
            } else {
                SBButton(L("Rescan"), icon: .refresh) { model.startScan() }.disabled(model.isCleaning)
            }
        }) {
            if model.report == nil || model.phase.isScanning {
                waiting(model)
            } else {
                results(model)
            }
        }
        .quickLookPreview($quickLook, in: model.focusedSet?.copies.map(\.url) ?? [])
        .onAppear {
            // This section is scanned when it is opened, not with the Overview.
            if model.phase == .idle, !model.context.isDemo { model.startScan() }
        }
        .onChange(of: app.settings.value.keepDuplicate) { _, rule in
            model.setKeepRule(rule)
        }
    }

    // MARK: - Before and during a scan

    @ViewBuilder
    private func waiting(_ model: DuplicatesModel) -> some View {
        Panel {
            if case .scanning(let what) = model.phase {
                SectionMessage(
                    L("Looking for copies"), what.isEmpty ? L("Listing files") : what, icon: .copies, busy: true)
            } else {
                SectionMessage(
                    L("Not scanned yet"),
                    L("A scan compares your files and lists the ones that are here more than once. It only reads."),
                    icon: .copies
                ) {
                    SBButton(L("Scan"), icon: .search) { model.startScan() }
                }
            }
        }
        .padding(.top, 4)
        FooterBar(model.phase.isScanning
            ? L("You can keep working. Sauber only reads during a scan, and never downloads a file from iCloud to compare it.")
            : model.footerNote)
    }

    // MARK: - Results

    @ViewBuilder
    private func results(_ model: DuplicatesModel) -> some View {
        SummaryLine(model.summaryFigure, model.summaryText)
        HStack(alignment: .top, spacing: 14) {
            Panel {
                VStack(spacing: 0) {
                    PanelHeader(model.panelTitle, note: model.panelNote, trailing: model.panelCount)
                    if model.sets.isEmpty {
                        SectionMessage(L("Nothing to list"), emptyText(model), icon: .check)
                    } else {
                        table(model)
                            .padding(.horizontal, 4)
                            .padding(.bottom, 4)
                    }
                    UnreadableNote(folders: model.report?.unreadable ?? [])
                }
            }
            inspector(model)
        }
        .frame(maxHeight: .infinity)
        FooterBar(model.footerNote) {
            PutBackButton()
            SBMenuButton(
                [(id: SauberSettings.KeepDuplicate.oldest, title: L("Keep the oldest copy")),
                 (id: SauberSettings.KeepDuplicate.newest, title: L("Keep the newest copy"))],
                selection: Binding(
                    get: { model.keepRule },
                    set: { rule in
                        // The setting is saved, so the next scan starts from the same rule.
                        app.settings.value.keepDuplicate = rule
                        model.setKeepRule(rule)
                    }),
                label: L("Which copy stays"))
                .disabled(model.isCleaning)
            SBButton(model.trashTitle, kind: .primary, size: .large, icon: .trash) {
                Task { await model.moveSelectedToTrash() }
            }
            .disabled(!model.canTrash)
        }
    }

    private func emptyText(_ model: DuplicatesModel) -> String {
        switch model.tab {
        case .exact:
            return L("No file over \(FilePhrases.sizeFloor(model.context.settings.value.duplicateMinimumBytes, units: app.units)) is here more than once.")
        case .similar:
            let skipped = model.report?.photosSkipped ?? 0
            return skipped > 0
                ? L("No look-alikes among the largest photos in Pictures, Desktop, Downloads and Documents. \(skipped) smaller ones were not compared.")
                : L("No photos in Pictures, Desktop, Downloads and Documents look alike.")
        }
    }

    private func table(_ model: DuplicatesModel) -> some View {
        let focused = model.focusedSet?.id
        return SBTable(
            columns: [
                SBColumn("", width: 0.06) { (row: DuplicatesModel.Row) in
                    switch row.content {
                    case .set(let set):
                        SBCheckbox(model.state(of: set), label: L("Include \(set.name)")) { model.toggle(set) }
                    case .more(let sets):
                        SBCheckbox(model.state(of: sets), label: L("Include the sets not listed")) { model.toggle(sets) }
                    }
                },
                SBColumn(L("File"), width: 0.38) { row in
                    Text(name(row)).font(.sb(12.5, .medium)).foregroundStyle(t.ink)
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                },
                // The fold has no kind, count or size of its own. Its cells are drawn empty
                // all the same, so the figure under "Frees" stays in its column.
                SBColumn(L("Kind"), width: 0.16) { row in
                    Num(set(row)?.kindTitle ?? "")
                },
                SBColumn(L("Copies"), width: 0.11, alignment: .trailing) { row in
                    Num(set(row).map { ByteFormat.count($0.copies.count) } ?? "")
                },
                SBColumn(L("Each"), width: 0.13, alignment: .trailing) { row in
                    Num(set(row).map { ($0.sizesDiffer ? "≤ " : "") + CopySize.string($0.eachBytes, units: app.units) } ?? "")
                },
                SBColumn(L("Frees"), width: 0.16, alignment: .trailing) { row in
                    FreesCell(model.frees(sets(row)), strong: row.id == focused)
                },
            ],
            rows: model.rows, rowHeight: 42, selection: focused,
            onSelect: { row in
                switch row.content {
                case .set(let set): model.focus(set)
                case .more: model.showAll()
                }
            })
    }

    private func set(_ row: DuplicatesModel.Row) -> DuplicateSet? {
        if case .set(let set) = row.content { return set }
        return nil
    }

    private func sets(_ row: DuplicatesModel.Row) -> [DuplicateSet] {
        switch row.content {
        case .set(let set): [set]
        case .more(let sets): sets
        }
    }

    private func name(_ row: DuplicatesModel.Row) -> String {
        switch row.content {
        case .set(let set): set.name
        case .more(let sets): L("\(sets.count) more sets")
        }
    }

    // MARK: - The inspector

    private func inspector(_ model: DuplicatesModel) -> some View {
        let set = model.focusedSet
        let plan = model.plan
        let live = !model.context.isDemo
        let keptID = set.flatMap { plan.keptID(in: $0) }
        let kept = set?.copies.first { $0.id == keptID }
        return Inspector(width: 300) {
            if let set, let kept {
                FilePreviewWell(
                    kind: set.kind, caption: set.kindTitle, detail: set.detail, url: live ? kept.url : nil)
                VStack(alignment: .leading, spacing: 0) {
                    Text(set.name).font(.sb(14, .semibold)).lineLimit(2).truncationMode(.middle)
                    Text(subtitle(set)).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ScrollView {
                    VStack(spacing: 6) {
                        // The copy that stays comes first, then the others from oldest to newest.
                        ForEach([kept] + set.copies.filter { $0.id != kept.id }) { copy in
                            CopyRow(
                                copy: copy, isKept: copy.id == kept.id, isRemoving: plan.isRemoving(copy, in: set),
                                when: when(copy, kept: kept, in: set, rule: model.keepRule),
                                toggle: { model.toggle(copy, in: set) },
                                reveal: live ? { NSWorkspace.shared.activateFileViewerSelecting([copy.url]) } : nil)
                        }
                        ForEach(notes(set), id: \.self) { note in
                            Text(note).font(.sb(11.5)).foregroundStyle(t.ink3)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                FilePreviewWell(kind: .other, caption: L("No set selected"), url: nil)
                Text("Select a set to see its copies and which one stays.")
                    .font(.sb(12.5)).foregroundStyle(t.ink3).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            FitButton(L("Quick Look"), icon: .eye) {
                if live, let kept { quickLook = kept.url }
            }
            .disabled(set == nil)
            FitButton(L("Swap")) { model.swapFocused() }
                .disabled(set == nil || model.isCleaning)
                .help("Keep the next copy instead")
        }
    }

    /// "2 identical copies · 412 MB each"
    private func subtitle(_ set: DuplicateSet) -> String {
        let count = set.copies.count
        let size = CopySize.string(set.eachBytes, units: app.units)
        switch set.match {
        case .exact: return L("\(count) identical copies · \(size) each")
        case .similar:
            return set.sizesDiffer ? L("\(count) similar photos · up to \(size)") : L("\(count) similar photos · \(size) each")
        }
    }

    /// The line under a copy's path: "Created 4 Mar 2025 · oldest", "Created 4 Mar 2025, 2 hours later".
    private func when(
        _ copy: DuplicateCopy, kept: DuplicateCopy, in set: DuplicateSet, rule: SauberSettings.KeepDuplicate
    ) -> String {
        let created = L("Created \(FileDate.day(copy.created))")
        guard copy.id == kept.id else { return "\(created), \(FileDate.apart(copy.created, from: kept.created))" }
        // The kept copy says why it was picked, as long as it is still the rule's choice.
        guard set.keeper(rule)?.id == kept.id else { return created }
        // These spaces do not break, so the date stays whole and no line starts with the dot.
        return "\(created) ·".replacingOccurrences(of: " ", with: "\u{00A0}") + " " + (rule == .oldest ? L("oldest") : L("newest"))
    }

    /// What to know before ticking a copy that Sauber left unticked.
    private func notes(_ set: DuplicateSet) -> [String] {
        [placeNote(set), sharingNote(set)].compactMap { $0 }
    }

    /// Names what copies of this set are part of, when they are part of something.
    private func placeNote(_ set: DuplicateSet) -> String? {
        let owners = Array(Set(set.copies.compactMap(\.partOf))).sorted()
        guard !owners.isEmpty else { return nil }
        let named = owners.dropFirst().reduce(owners[0]) { L("\($0) or \($1)") }
        return L("A copy here is part of \(named) and may be needed where it is. Sauber never ticks such a copy for you.")
    }

    /// Why removing copies of this set frees less than their size, when it does.
    private func sharingNote(_ set: DuplicateSet) -> String? {
        if set.copies.contains(where: { $0.hardLinks > 1 }) {
            return L("A copy here has another name elsewhere on the disk (a hard link). Removing it frees nothing while that name stays.")
        }
        if set.copies.contains(where: { $0.cloneID != nil && $0.privateBytes < $0.bytes }) {
            return L("Some of these copies share their storage with another file (APFS clones). Removing one of them frees little or nothing while the other stays.")
        }
        return nil
    }
}

/// One copy in the inspector: a tick, its path and date, and whether it stays or goes.
private struct CopyRow: View {
    @Environment(\.theme) private var t
    let copy: DuplicateCopy
    let isKept: Bool
    let isRemoving: Bool
    let when: String
    let toggle: () -> Void
    let reveal: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            SBCheckbox(CheckState(isRemoving), label: L("Remove \(copy.displayPath)"), action: toggle)
            VStack(alignment: .leading, spacing: 3) {
                Text(breakable(copy.displayPath))
                    .font(.sbMono(11)).lineSpacing(2.5).foregroundStyle(t.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(when).font(.sb(11.5)).lineSpacing(1).foregroundStyle(t.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isKept {
                Pill(L("Kept"), tone: .accent, icon: .check)
            } else {
                Pill(isRemoving ? L("To Trash") : L("Stays"))
            }
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .background(t.panel2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contextMenu {
            if let reveal { Button("Reveal in Finder", action: reveal) }
        }
        .accessibilityElement(children: .contain)
    }

    /// A path may break after any slash or hyphen, as in the design.
    private func breakable(_ path: String) -> String {
        path.replacingOccurrences(of: "/", with: "/\u{200B}").replacingOccurrences(of: "-", with: "-\u{200B}")
    }
}

/// The "Frees" figure of a row: plain for ticked copies, quiet when nothing is ticked and the
/// figure is only what the row could free.
private struct FreesCell: View {
    @Environment(\.theme) private var t
    @Environment(\.byteUnits) private var units
    let frees: (bytes: Int64, isOffer: Bool)
    let strong: Bool

    init(_ frees: (bytes: Int64, isOffer: Bool), strong: Bool) {
        self.frees = frees
        self.strong = strong
    }

    var body: some View {
        let text = CopySize.string(frees.bytes, units: units)
        if frees.isOffer {
            Text(text).font(.sb(12.5, strong ? .semibold : .regular)).foregroundStyle(t.ink3).tabular().lineLimit(1)
                .help("Nothing is ticked here. This is what removing the spare copies would free.")
        } else {
            Num(text, strong: strong)
        }
    }
}
