import SauberCore
import SwiftUI

/// One area of the Developer screen: a head with the selected size, then its rows.
struct DeveloperPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    let group: DeveloperGroup
    /// How long a project must be untouched for its build folders to count as stale.
    let staleDays: Int
    let model: DeveloperModel

    var body: some View {
        // The bars of one panel share a scale: the biggest row fills the bar.
        let scale = group.rows.map(\.totalBytes).max() ?? 0
        // The panels have their hairline border outside the rows, so the content
        // sits one point inside it.
        Panel(padding: 1) {
            VStack(spacing: 0) {
                DeveloperPanelHead(
                    title: group.title, icon: Self.icon(group.id),
                    marker: group.id == .buildFolders && !group.rows.isEmpty ? L("untouched for \(staleDays) days") : nil,
                    trailing: trailing)
                ForEach(group.rows) { row in
                    Hairline()
                    DeveloperRowView(row: row, scale: scale, model: model)
                }
                if let note = group.note {
                    Hairline()
                    HStack(spacing: 9) {
                        SBIcon(.info, size: 15).foregroundStyle(t.ink3)
                        Text(note).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 33)
                }
            }
        }
    }

    static func icon(_ id: DeveloperGroupID) -> Icon {
        switch id {
        case .packageCaches: .box
        case .containers: .layers
        case .virtualMachines: .screen
        case .emulators: .phone
        case .xcode: .hammer
        case .buildFolders: .folder
        case .worktrees: .copies
        case .aiTools: .chip
        }
    }

    /// "55.5 GB · all selected", "7.0 of 24.3 GB selected", "24.3 GB · none selected".
    private var trailing: String {
        let (selected, total) = model.figures(of: group)
        guard total > 0 else { return "" }
        if selected == 0 { return L("\(app.size(total)) · none selected") }
        if selected >= total { return L("\(app.size(total)) · all selected") }
        return L("\(DeveloperFormat.part(selected, of: total, units: app.units)) selected")
    }
}

/// Sizes as the Developer rows word them.
nonisolated enum DeveloperFormat {
    /// "7.0 of 24.3 GB" when both are counted in the same unit, "850 MB of 24.3 GB" otherwise.
    static func part(_ part: Int64, of whole: Int64, units: ByteUnits) -> String {
        let a = ByteFormat.parts(part, units: units), b = ByteFormat.parts(whole, units: units)
        return a.unit == b.unit ? L("\(a.value) of \(b.value) \(b.unit)") : L("\(a.value) \(a.unit) of \(b.value) \(b.unit)")
    }
}

/// The head of a Developer panel. Like `PanelHeader`, with a colour swatch before the note
/// so "untouched for 30 days" reads as the key to the bars below it.
struct DeveloperPanelHead: View {
    @Environment(\.theme) private var t
    let title: String
    let icon: Icon
    let marker: String?
    let trailing: String

    var body: some View {
        HStack(spacing: 10) {
            IconTile(icon, size: 28, tone: .accent)
            Text(title).font(.sb(13.5, .semibold)).lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
                .raised()
            if let marker {
                HStack(spacing: 6) {
                    Swatch(.safe, size: 9)
                    Text(marker).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(1).raised()
                }
            }
            Spacer(minLength: 0)
            Text(trailing).font(.sb(12)).foregroundStyle(t.ink3).tabular().lineLimit(1).fixedSize().raised()
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }
}

/// One row: a checkbox, the name, the evidence or a sentence, and the size.
struct DeveloperRowView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    let row: DeveloperRow
    /// The size that fills the bar, for rows that draw one.
    let scale: Int64
    let model: DeveloperModel

    var body: some View {
        let state = model.checkState(of: row)
        HStack(spacing: 11) {
            SBCheckbox(state, label: L("Include \(row.title)")) { model.toggle(row) }
                .disabled(row.blocked != nil || model.isCleaning)
                .opacity(row.blocked == nil ? 1 : 0.45)
            switch row.layout {
            case .oneLine:
                Text(row.title).font(.sb(13, .medium)).lineLimit(1).fixedSize().raised()
                // Set a touch tighter, so the evidence takes the width it has in the design.
                PathText(row.detail, places: showsPath ? places : []).font(.sbMono(11)).tracking(-0.16).foregroundStyle(t.ink3)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .raised()
            case .twoLine:
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).font(.sb(13, .medium)).lineLimit(1)
                    Text(row.detail).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(1).truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .raised()
            case .bar:
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).font(.system(size: 12, weight: .medium, design: .monospaced)).tracking(-0.18)
                        .lineLimit(1)
                    Text(row.detail).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .raised()
                StaleBar(stale: row.staleBytes, total: row.totalBytes, scale: scale)
            }
            if row.holdsData { Pill(L("Holds data"), tone: .amber) }
            if let blocked = row.blocked { Pill(blocked) }
            figure
        }
        .padding(.horizontal, 14)
        // 34 and 46 points with the hairline above the row.
        .frame(height: row.layout == .oneLine ? 33 : 45)
        .contentShape(Rectangle())
        .hoverRow()
        .onTapGesture { model.toggle(row) }
        .pathMenu(places)
        .help(help)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.holdsData
            ? L("\(row.title), \(app.size(shown.figure)), holds data") : "\(row.title), \(app.size(shown.figure))")
        .accessibilityValue(state == .on ? L("selected") : state == .mixed ? L("partly selected") : L("not selected"))
        .accessibilityHint(row.evidence)
        .accessibilityAction { model.toggle(row) }
        .agentPlace(.row, row.title, id: row.id, value: app.size(shown.figure))
        .id(row.id)
    }

    /// The detail is a folder, not a command or a sentence: only then a click opens it.
    private var showsPath: Bool { row.detail.hasPrefix("~") || row.detail.hasPrefix("/") }

    /// Every folder and file the row stands for.
    private var places: [URL] { row.parts.flatMap(\.paths) }

    /// The figure the row shows, and the whole it is a part of when that is more.
    ///
    /// A row offers its stale part, so that is the figure until the user selects more.
    private var shown: (figure: Int64, whole: Int64?) {
        let selected = row.bytes(model.selection(of: row))
        let total = row.totalBytes
        let figure = selected > 0 ? selected : (row.staleBytes > 0 ? row.staleBytes : total)
        return (figure, row.showsTotal && figure < total ? total : nil)
    }

    private var figure: some View {
        let (figure, whole) = shown
        return VStack(alignment: .trailing, spacing: 3) {
            Text(app.size(figure)).font(.sb(13, .semibold))
            if let whole {
                Text("of \(app.size(whole))").font(.sb(11.5)).foregroundStyle(t.ink3)
            }
        }
        .tabular()
        .lineLimit(1)
        .fixedSize()
        .frame(minWidth: row.layout == .bar ? 70 : nil, alignment: .trailing)
        .raised(whole == nil ? 1 : 0.5)
    }

    private var help: String {
        var lines = [row.why, row.whatHappens].filter { !$0.isEmpty }
        if !row.evidence.isEmpty, row.evidence != row.detail { lines.append(row.evidence) }
        return lines.joined(separator: "\n")
    }
}

/// A two-part bar: the stale part in the accent colour, the rest in slate, both to the
/// same scale across a panel.
struct StaleBar: View {
    @Environment(\.theme) private var t
    let stale: Int64
    let total: Int64
    let scale: Int64
    var width: CGFloat = 150

    var body: some View {
        let unit = scale > 0 ? width / CGFloat(scale) : 0
        let first = (CGFloat(stale) * unit).rounded(), second = (CGFloat(max(total - stale, 0)) * unit).rounded()
        // On the longest row the gap between the two parts comes out of the bar.
        let usable = first > 0 && second > 0 ? width - 2 : width
        let shrink = first + second > usable ? usable / (first + second) : 1
        let a = first * shrink, b = second * shrink
        HStack(spacing: 2) {
            if a > 0 { Capsule().fill(t.mark).frame(width: a, height: 6) }
            if b > 0 { Capsule().fill(t.keep2).frame(width: b, height: 6) }
            Spacer(minLength: 0)
        }
        .frame(width: width, alignment: .leading)
        .accessibilityHidden(true)
    }
}

private extension View {
    /// Lifts text by a point. The system font sits a little lower in its line than the
    /// design's, and this puts the words where they belong beside the checkboxes.
    func raised(_ points: CGFloat = 1) -> some View {
        offset(y: -points)
    }
}
