import SauberCore
import SwiftUI

/// The Disk Map: the home folder as blocks sized by what they hold and coloured by what
/// Sauber thinks of them. It shows; it never removes anything.
public struct DiskMapScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        let model = app.diskMap
        let summary = model.summary(units: app.units)
        ScreenScaffold(SectionID.diskMap.title, tools: {
            SBMenuButton(
                model.volumes.map { (id: $0.id, title: $0.name) },
                selection: Binding(get: { model.volume.id }, set: { model.choose(volume: $0) }),
                label: L("Disk"))
            SBButton(L("Rescan"), icon: .refresh) {
                Task { await model.rescan() }
            }
            .disabled(model.phase.isScanning)
        }) {
            SummaryLine(summary.figure, summary.text)
            HStack(alignment: .top, spacing: 14) {
                Panel { DiskMapPane(model: model) }
                Panel { DiskMapList(model: model) }
                    .frame(width: 300)
            }
            .frame(maxHeight: .infinity)
            DiskMapFooter(model: model)
        }
        .task { await model.scanIfNeeded() }
        .task { await model.refreshVolumes() }
    }
}

// MARK: - The map and what is above it

/// The left panel: the path, the key to the three states, and the treemap.
private struct DiskMapPane: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    let model: DiskMapModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                DiskMapCrumbs(model: model)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                if model.isListingDeeper || (model.phase.isScanning && model.current != nil) {
                    HStack(spacing: 6) {
                        Spinner(size: 14)
                        Text(model.isListingDeeper ? L("Listing what is inside") : L("Measuring again"))
                            .font(.sb(12)).foregroundStyle(t.ink3).lineLimit(1)
                    }
                    .fixedSize()
                }
                HStack(spacing: 16) {
                    key(.keep, L("Keep"))
                    key(.review, L("Worth a look"))
                    key(.safe, L("Safe to clear"))
                }
                .fixedSize()
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            content
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
        }
        // The panel's hairline is drawn over its edge; the design counts it as part of the box.
        .padding(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var content: some View {
        if let folder = model.current {
            if folder.bytes > 0 {
                DiskMapTreemap(
                    folder: folder, selection: model.selection, units: app.units, label: mapLabel(folder),
                    onClick: { model.click($0) }, onOpen: { model.zoom(into: $0) })
            } else {
                message(folder.unreadable ? L("Sauber could not open this folder.") : L("Nothing in this folder takes space."))
            }
        } else if case .failed(let why) = model.phase {
            message(why)
        } else {
            VStack(spacing: 12) {
                Spinner(size: 22)
                if case .scanning(let what) = model.phase, !what.isEmpty {
                    Text(what).font(.sbMono(12)).foregroundStyle(t.ink3).lineLimit(1).truncationMode(.middle)
                }
                if let p = model.progress, p.total > 0 {
                    Text(L("\(ByteFormat.count(p.finished)) of \(p.total) folders measured"))
                        .font(.sb(12)).foregroundStyle(t.ink3).tabular()
                }
            }
            .padding(.horizontal, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.sb(12.5)).foregroundStyle(t.ink3)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func key(_ kind: TileKind, _ name: String) -> some View {
        HStack(spacing: 6) {
            Swatch(kind, size: 10)
            Text(name).font(.sb(12)).foregroundStyle(t.ink2).lineLimit(1)
        }
    }

    /// The map in words, for a screen reader.
    private func mapLabel(_ folder: DiskMapNode) -> String {
        var sentences = [model.currentTitle == L("Home") ? L("Treemap of the home folder.") : L("Treemap of \(model.currentTitle).")]
        let items = model.items
        if let first = items.first {
            let size = Fmt.size(first.bytes, app.units)
            sentences.append(items.count > 1
                ? L("\(first.title) is the largest block at \(size), then \(items[1].title) at \(Fmt.size(items[1].bytes, app.units)).")
                : L("\(first.title) is the largest block at \(size)."))
        }
        if let selected = model.selected {
            let around = model.selection.count > 1 ? folder.node(at: model.selection.dropLast()) : nil
            sentences.append(around.map { L("\(selected.title) inside \($0.title) is selected.") } ?? L("\(selected.title) is selected."))
        }
        return sentences.joined(separator: Localization.gap)
    }
}

/// The path above the map: the disk, then each folder down to the one on show. Every step
/// but the last goes back up to it.
private struct DiskMapCrumbs: View {
    @Environment(\.theme) private var t
    let model: DiskMapModel

    /// More steps than this and the middle ones are left out.
    private static let most = 5

    var body: some View {
        let all = model.crumbs
        let shown = all.count > Self.most ? [all[0]] + all.suffix(Self.most - 2) : all
        HStack(spacing: 6) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, crumb in
                if index > 0 {
                    SBIcon(.chevron, size: 12, weight: .semibold).foregroundStyle(t.ink3)
                    if index == 1, shown.count < all.count {
                        Text("…").font(.sb(12.5)).foregroundStyle(t.ink3)
                        SBIcon(.chevron, size: 12, weight: .semibold).foregroundStyle(t.ink3)
                    }
                }
                if crumb.isCurrent {
                    label(crumb).font(.sb(12.5, .semibold)).foregroundStyle(crumb.isDisk ? t.ink2 : t.ink)
                        .accessibilityAddTraits(.isHeader)
                } else {
                    Button {
                        model.go(to: crumb)
                    } label: {
                        label(crumb).font(.sb(12.5)).foregroundStyle(t.ink2).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(crumb.isDisk ? L("Map all of \(crumb.title)") : L("Back to \(crumb.title)"))
                }
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Path")
    }

    private func label(_ crumb: DiskMapModel.Crumb) -> some View {
        HStack(spacing: 7) {
            if crumb.isDisk { SBIcon(.drive, size: 15) }
            Text(crumb.title)
        }
    }
}

// MARK: - The list

/// The right panel: what is in the folder on show, largest first.
private struct DiskMapList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    let model: DiskMapModel

    var body: some View {
        let items = model.items
        let largest = items.first?.bytes ?? 0
        VStack(spacing: 0) {
            PanelHeader(model.currentTitle, note: L("Largest first"), trailing: items.isEmpty ? "" : L("\(items.count) items"))
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(items) { node in
                        DiskMapRow(
                            node: node, size: Fmt.size(node.bytes, app.units),
                            fraction: largest > 0 ? Double(node.bytes) / Double(largest) : 0,
                            selected: model.selection.first == node.id,
                            onSelect: { model.select([node.id]) }, onOpen: { model.zoom(into: [node.id]) })
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
        }
        .padding(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// One item of the list: its name, its size, and a bar in three parts for the three states.
private struct DiskMapRow: View {
    @Environment(\.theme) private var t
    let node: DiskMapNode
    let size: String
    let fraction: Double
    let selected: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(node.title).font(.sb(13, .medium)).foregroundStyle(t.ink).lineLimit(1).truncationMode(.middle)
                    if node.unreadable || node.unreadableInside > 0 {
                        SBIcon(.lock, size: 12).foregroundStyle(t.ink3)
                            .help(node.unreadable ? L("Sauber could not open this folder.") : L("Part of this folder could not be read."))
                    }
                    Spacer(minLength: 0)
                    Text(size).font(.sb(12)).foregroundStyle(t.ink2).tabular().lineLimit(1).fixedSize()
                }
                DiskMapStateBar(node: node, fraction: fraction)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(selected ? t.panel2 : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded { onOpen() })
        .hoverRow()
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: "Open") { onOpen() }
    }
}

// MARK: - The footer

/// The bar at the bottom: the path of the selected block, what is in it, and where to go
/// with it.
private struct DiskMapFooter: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    let model: DiskMapModel

    var body: some View {
        let path = model.focusPath
        HStack(spacing: 10) {
            // Under each other: side by side, a long note left no room for the path.
            VStack(alignment: .leading, spacing: 4) {
                if !path.isEmpty {
                    Text(path).font(.sbMono(12)).foregroundStyle(t.ink).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Text(model.focusNote(units: app.units)).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(2)
            }
            Spacer(minLength: 0)
            if model.focus != nil {
                SBButton(L("Reveal"), size: .large, icon: .reveal) { model.reveal() }
                    .disabled(path.isEmpty)
                if let section = model.focusSection {
                    SBButton(L("Open in \(section.title)"), kind: .primary, size: .large) { app.selection = section }
                }
            }
        }
        .frame(height: 76)
    }
}
