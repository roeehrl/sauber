import SauberCore
import SwiftUI

/// The clean that is running now, as the window shows it: which section, what is in hand,
/// how far it is and how much is gone.
public struct CleanActivity: Equatable, Sendable {
    public var section: SectionID
    /// The row in hand: "Git worktrees", "Xcode DerivedData".
    public var title: String
    /// The folder, file or command in hand, as it is shown.
    public var path: String?
    public var done: Int
    public var total: Int
    public var freedBytes: Int64
    /// Stop was chosen; the item in hand is being finished.
    public var isStopping: Bool

    /// How far the clean is, from 0 to 1.
    public var fraction: Double {
        total > 0 ? min(max(Double(done) / Double(total), 0), 1) : 0
    }

    /// The clean a model reports, with what the sections before it freed.
    static func of(_ section: SectionID, _ progress: CleanProgress?, stopping: Bool, freedBefore: Int64) -> CleanActivity {
        CleanActivity(
            section: section, title: progress?.title ?? "", path: progress?.path, done: progress?.done ?? 0,
            total: progress?.total ?? 0, freedBytes: freedBefore + (progress?.freedBytes ?? 0), isStopping: stopping)
    }
}

public extension AppModel {
    /// The clean that is running, wherever it was started, or nil.
    var cleanActivity: CleanActivity? {
        let overall = phase == .cleaning ? cleanProgress : nil
        let before = overall?.freedBytes ?? 0
        if developer.isCleaning {
            return .of(.developer, developer.cleanProgress, stopping: developer.isStopping, freedBefore: before)
        }
        if systemJunk.isCleaning {
            return .of(.systemJunk, systemJunk.cleanProgress, stopping: systemJunk.isStopping, freedBefore: before)
        }
        // A section that only moves files to the Trash says no more than its name.
        guard let overall else { return nil }
        return CleanActivity(
            section: .overview, title: overall.title, path: nil, done: overall.done, total: overall.total,
            freedBytes: overall.freedBytes, isStopping: false)
    }

    /// Whether the card for the running clean belongs on the screen that is showing: on the
    /// section that is cleaned, and on the Overview.
    var showsCleanActivity: Bool {
        guard let activity = cleanActivity else { return false }
        return selection == activity.section || selection == .overview
    }
}

/// What a clean is doing, while it does it: tiles that empty as it goes, what is being
/// removed now, how much is gone, and Stop.
struct CleanActivityCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    let activity: CleanActivity

    static let width: CGFloat = 580

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            CleanTiles(fraction: activity.fraction, stopping: activity.isStopping)
            VStack(alignment: .leading, spacing: 5) {
                Text(activity.section == .overview ? L("Cleaning") : L("Cleaning \(activity.section.title)"))
                    .font(.sb(11, .semibold)).kerning(0.6).textCase(.uppercase)
                    .foregroundStyle(t.ink3)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(app.size(activity.freedBytes))
                        .font(.sb(24, .semibold)).kerning(-0.5).tabular()
                        .contentTransition(.numericText())
                    Text(L("cleared so far")).font(.sb(13)).foregroundStyle(t.ink2)
                }
                Text(inHand).font(.sb(13, .medium)).lineLimit(1).truncationMode(.tail)
                if activity.isStopping {
                    Text(L("What is removed stays removed. The rest stays where it is."))
                        .font(.sb(11.5)).foregroundStyle(t.ink3).lineLimit(1)
                } else {
                    Text(activity.path ?? " ")
                        .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(t.ink3)
                        .lineLimit(1).truncationMode(.middle)
                        .accessibilityHidden(activity.path == nil)
                }
                bar
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                if activity.isStopping {
                    HStack(spacing: 8) {
                        Spinner(size: 14)
                        Text(L("Stopping…")).font(.sb(13, .semibold))
                    }
                    .frame(height: 30)
                } else {
                    SBButton(L("Stop"), icon: .stop) { app.stopCleaning() }
                        .help(L("Stops after the item in hand. What is removed stays removed."))
                }
                Text(L("Free now")).font(.sb(11)).foregroundStyle(t.ink3)
                Text(app.size(app.volume.freeBytes)).font(.sb(13, .semibold)).tabular()
                    .foregroundStyle(t.accentText)
                    .contentTransition(.numericText())
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(width: Self.width)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(t.panel)
                .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(t.line2, lineWidth: 1))
        .animation(.easeOut(duration: 0.3), value: activity.freedBytes)
        .task {
            // The free space is the one figure that moves inside a long removal.
            guard !app.context.isDemo else { return }
            while !Task.isCancelled {
                app.refreshVolume()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Cleaning"))
    }

    private var inHand: String {
        if activity.isStopping { return L("Finishing the item in hand") }
        if activity.title.isEmpty { return L("Getting ready…") }
        // "Clearing", as everywhere else: a row is often named after an app whose cache goes,
        // and "Removing Safari" would read as if the app itself went.
        guard activity.total > 1 else { return L("Clearing \(activity.title)…") }
        let position = "\(ByteFormat.count(min(activity.done + 1, activity.total))) / \(ByteFormat.count(activity.total))"
        return L("Clearing \(activity.title)…") + "  ·  " + position
    }

    private var bar: some View {
        GeometryReader { area in
            ZStack(alignment: .leading) {
                Capsule().fill(t.glass)
                Capsule().fill(activity.isStopping ? t.ink3 : t.accent)
                    .frame(width: max(area.size.width * activity.fraction, 6))
            }
        }
        .frame(height: 4)
        .padding(.top, 3)
        .animation(.easeOut(duration: 0.35), value: activity.fraction)
        .accessibilityHidden(true)
    }
}

/// A block of tiles, as on the Overview: they empty from the left as the clean goes on, and
/// the one in hand glows.
private struct CleanTiles: View {
    @Environment(\.theme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stillMoment) private var still
    let fraction: Double
    let stopping: Bool

    private static let columns = 6
    private static let rows = 5
    private static let side: CGFloat = 9
    private static let gap: CGFloat = 3

    var body: some View {
        let count = Self.columns * Self.rows
        let emptied = min(Int((fraction * Double(count)).rounded(.down)), count - 1)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || still != nil || stopping)) { clock in
            let time = still.map { $0.turn * 1.2 } ?? clock.date.timeIntervalSinceReferenceDate
            VStack(spacing: Self.gap) {
                ForEach(0 ..< Self.rows, id: \.self) { row in
                    HStack(spacing: Self.gap) {
                        ForEach(0 ..< Self.columns, id: \.self) { column in
                            // Column by column, so the block empties from the left.
                            let index = column * Self.rows + row
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(fill(index, emptied: emptied, time: time))
                                .frame(width: Self.side, height: Self.side)
                        }
                    }
                }
            }
        }
        .animation(.easeOut(duration: 0.4), value: emptied)
        .accessibilityHidden(true)
    }

    private func fill(_ index: Int, emptied: Int, time: Double) -> Color {
        if index < emptied { return t.glass }
        guard !stopping else { return t.ink3.opacity(0.5) }
        if index == emptied {
            // The tile in hand breathes; with motion reduced it stays half lit.
            let glow = reduceMotion ? 0.55 : 0.35 + 0.65 * (0.5 + 0.5 * sin(time * 2 * .pi / 1.2))
            return t.accent.opacity(glow)
        }
        // A slow ripple runs over what is still to go.
        let ripple = reduceMotion ? 0 : 0.12 * sin(time * 2 * .pi / 2.4 - Double(index) * 0.45)
        return t.accent.opacity(0.78 + ripple)
    }
}
