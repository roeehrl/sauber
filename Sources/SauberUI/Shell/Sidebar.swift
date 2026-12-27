import SauberCore
import SwiftUI

/// The floating panel on the left: the sections with their sizes, and the disk at its foot.
public struct Sidebar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public static let width: CGFloat = 228

    public init() {}

    private static let groups: [(String?, [(SectionID, Icon)])] = [
        (nil, [(.overview, .tiles)]),
        (L("Clean"), [(.systemJunk, .sparkle), (.developer, .code), (.largeFiles, .archive), (.duplicates, .copies)]),
        (L("Manage"), [(.applications, .window), (.startup, .power), (.maintenance, .sliders)]),
        (L("Inspect"), [(.diskMap, .treemap), (.protection, .shield)]),
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The window's close, minimise and zoom buttons sit here.
            Color.clear.frame(height: 46)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(Self.groups.enumerated()), id: \.offset) { _, group in
                    if let name = group.0 {
                        Text(name).font(.sb(11, .semibold)).foregroundStyle(t.ink3)
                            .padding(.init(top: 16, leading: 10, bottom: 6, trailing: 10))
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(group.1.filter { app.visibleSections.contains($0.0) }, id: \.0) { section, icon in
                        NavRow(section: section, icon: icon)
                    }
                }
            }
            Spacer(minLength: 0)
            if app.edition.has(.updater) { UpdateSlot() }
            DiskMeter()
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 10)
        .frame(width: Self.width)
        .background(t.side, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(t.sideLine, lineWidth: 1))
        .padding(.init(top: 8, leading: 8, bottom: 8, trailing: 0))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sauber sections")
    }
}

private struct NavRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    let section: SectionID
    let icon: Icon

    var body: some View {
        let on = app.selection == section
        Button {
            app.selection = section
        } label: {
            HStack(spacing: 0) {
                SBIcon(icon, size: 17).foregroundStyle(on ? t.accentText : t.ink3).padding(.trailing, 10)
                Text(app.title(of: section)).font(.sb(13, .medium)).foregroundStyle(on ? t.ink : t.ink2).lineLimit(1).minimumScaleFactor(0.86).truncationMode(.tail)
                    .help(app.title(of: section))
                Spacer(minLength: 6)
                if app.phase != .ready, app.phase != .scanning, let badge = app.sidebarBadge(for: section) {
                    Text(badge).font(.sb(11.5)).foregroundStyle(on ? t.ink2 : t.ink3).tabular().lineLimit(1).fixedSize().layoutPriority(1)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(on ? t.navActive : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Above the disk: the one-time question about checking for new versions, or a link to a
/// version that is waiting.
private struct UpdateSlot: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        switch app.updates.notice {
        case .none:
            EmptyView()
        case .available(let version):
            Button {
                app.openSettings(.updates)
            } label: {
                HStack(spacing: 9) {
                    SBIcon(.download, size: 16)
                    Text("Sauber \(version) is available").font(.sb(12.5, .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(t.accentText)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 8)
        case .ask:
            VStack(alignment: .leading, spacing: 8) {
                Text("Check daily for new versions?").font(.sb(12)).foregroundStyle(t.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    smallButton(L("Yes")) { app.updates.answer(true) }
                    smallButton(L("No")) { app.updates.answer(false) }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
        }
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.sb(12, .medium)).foregroundStyle(t.ink)
                .padding(.horizontal, 13)
                .frame(height: 24)
                .background(t.glass, in: Capsule(style: .circular))
                .overlay(Capsule(style: .circular).strokeBorder(t.glassLine, lineWidth: 1))
                .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
    }
}

/// The startup disk in one line: what is kept, worth a look, safe to clear, and free.
private struct DiskMeter: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        let v = app.volume
        let total = Double(max(v.totalBytes, 1))
        let scanned = app.phase == .results || app.phase == .cleaning
        let parts: [(Double, Color)] = scanned
            ? [(Double(app.keepBytes) / total, t.keep2), (Double(app.reviewBytes) / total, t.accentLine), (Double(app.safeBytes) / total, t.mark)]
            : app.phase == .done
                ? [(Double(max(v.usedBytes - app.reviewBytes, 0)) / total, t.keep2), (Double(app.reviewBytes) / total, t.accentLine)]
                : [(Double(v.usedBytes) / total, t.keep2)]
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SBIcon(.drive, size: 16)
                Text(v.name).font(.sb(12.5, .medium)).lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    app.openSettings(.general)
                } label: {
                    SBIcon(.gear, size: 16).foregroundStyle(t.ink3).contentShape(Rectangle().inset(by: -6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
                .help("Settings")
            }
            .foregroundStyle(t.ink2)
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        if part.0 > 0 {
                            Rectangle().fill(part.1).frame(width: max(geo.size.width * part.0 - 2, 1))
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 5)
            .background(t.free)
            .clipShape(Capsule(style: .circular))
            .accessibilityHidden(true)
            Text("\(Fmt.size(v.freeBytes, app.units)) free of \(Fmt.size(v.totalBytes, app.units))")
                .font(.sb(11.5)).foregroundStyle(t.ink3).tabular().lineLimit(1)
        }
        .padding(.init(top: 12, leading: 10, bottom: 4, trailing: 10))
        .overlay(alignment: .top) { Hairline() }
    }
}
