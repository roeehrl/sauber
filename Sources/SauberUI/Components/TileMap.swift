import SauberCore
import SwiftUI

/// The states a tile can be in.
public enum TileKind: Sendable, Equatable {
    /// Leave it.
    case keep
    /// Worth a look: outlined mint.
    case review
    /// Safe to clear: solid mint.
    case safe
    /// Free space.
    case free
    /// Cleared just now: a dashed outline.
    case freed
    /// Not looked at yet, while a scan is running.
    case pending
}

public struct TileSegment: Sendable, Equatable {
    public var count: Int
    public var kind: TileKind

    public init(_ count: Int, _ kind: TileKind) {
        self.count = count
        self.kind = kind
    }
}

/// The disk drawn as tiles, filled column by column.
public nonisolated enum TileLayout {
    /// How many gigabytes one tile stands for. A 1 TB disk has one tile per gigabyte; smaller
    /// and larger disks get smaller and larger tiles, so that the map is about as wide on
    /// every Mac.
    public static func gigabytesPerTile(totalGigabytes: Double) -> Double {
        var tile = 0.25
        while totalGigabytes / tile > 1400 { tile *= 2 }
        return tile
    }

    /// Rounds four sizes to whole tiles that add up to `total`, giving the rounding
    /// remainder to the largest part so no state disappears or appears from rounding.
    public static func tiles(for parts: [Double], total: Int) -> [Int] {
        let sum = parts.reduce(0, +)
        guard sum > 0, total > 0 else { return parts.map { _ in 0 } }
        var counts = parts.map { Int(($0 / sum * Double(total)).rounded(.down)) }
        // A part that exists gets at least one tile.
        for i in parts.indices where parts[i] > 0 && counts[i] == 0 { counts[i] = 1 }
        var diff = total - counts.reduce(0, +)
        let order = parts.indices.sorted {
            let fa = parts[$0] / sum * Double(total), fb = parts[$1] / sum * Double(total)
            return fa - fa.rounded(.down) > fb - fb.rounded(.down)
        }
        var i = 0
        while diff > 0, !order.isEmpty {
            counts[order[i % order.count]] += 1
            diff -= 1
            i += 1
        }
        while diff < 0 {
            guard let biggest = counts.indices.max(by: { counts[$0] < counts[$1] }), counts[biggest] > 1 else { break }
            counts[biggest] -= 1
            diff += 1
        }
        return counts
    }

    /// How empty the `index`th of `count` tiles is, from 0 to 1, when `progress` of the way
    /// from "safe to clear" to "cleared" is done. They empty one after the other.
    public static func emptied(_ index: Int, of count: Int, at progress: Double) -> Double {
        guard count > 0 else { return 1 }
        // The share of the time in which one tile changes.
        let each = 0.25
        return min(max((progress * (1 + each) - Double(index) / Double(count)) / each, 0), 1)
    }

    public static func columns(total: Int, rows: Int) -> Int {
        max((total + rows - 1) / max(rows, 1), 1)
    }
}

/// The tile map itself. It takes the width it is given and keeps its proportions.
public struct TileMap: View, Animatable {
    @Environment(\.theme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let segments: [TileSegment]
    let rows: Int
    /// Tile size as a share of the distance between tiles.
    let tileRatio: CGFloat
    let cornerRatio: CGFloat
    /// Outline of a "worth a look" tile as a share of the tile.
    let strokeRatio: CGFloat
    let sweeping: Bool
    /// How far the tiles that were just cleared have emptied.
    var emptied: Double
    let label: String

    public nonisolated var animatableData: Double {
        get { emptied }
        set { emptied = newValue }
    }

    public init(
        _ segments: [TileSegment], rows: Int = 17, tileRatio: CGFloat = 13.0 / 16.5, cornerRatio: CGFloat = 3.2 / 13.0,
        strokeRatio: CGFloat = 1.4 / 13.0, sweeping: Bool = false, emptied: Double = 1, label: String
    ) {
        self.segments = segments
        self.rows = rows
        self.tileRatio = tileRatio
        self.cornerRatio = cornerRatio
        self.strokeRatio = strokeRatio
        self.sweeping = sweeping
        self.emptied = emptied
        self.label = label
    }

    private var total: Int { segments.reduce(0) { $0 + $1.count } }
    private var columns: Int { TileLayout.columns(total: max(total, 1), rows: rows) }

    public var body: some View {
        let cols = CGFloat(columns), r = CGFloat(rows)
        // Width is cols pitches minus one gap; height likewise.
        let aspect = (cols - (1 - tileRatio)) / (r - (1 - tileRatio))
        Canvas { ctx, size in
            draw(&ctx, size: size)
        }
        .aspectRatio(aspect, contentMode: .fit)
        .overlay {
            if sweeping, !reduceMotion {
                SweepBand().allowsHitTesting(false)
            }
        }
        .clipped()
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isImage)
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize) {
        let cols = CGFloat(columns)
        let pitch = size.width / (cols - (1 - tileRatio))
        let tile = pitch * tileRatio
        let radius = tile * cornerRatio
        var index = 0
        for seg in segments {
            for position in 0..<seg.count {
                let c = index / rows, r = index % rows
                index += 1
                let rect = CGRect(x: CGFloat(c) * pitch, y: CGFloat(r) * pitch, width: tile, height: tile)
                let shape = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
                switch seg.kind {
                case .keep: ctx.fill(shape, with: .color(t.keep))
                case .safe: ctx.fill(shape, with: .color(t.mark))
                case .free: ctx.fill(shape, with: .color(t.free))
                case .pending: ctx.fill(shape, with: .color(t.keep4))
                case .review:
                    let sw = tile * strokeRatio
                    let inner = Path(roundedRect: rect.insetBy(dx: sw / 2, dy: sw / 2), cornerRadius: max(radius - sw / 2, 0.4), style: .continuous)
                    ctx.fill(inner, with: .color(t.accentSoft))
                    ctx.stroke(inner, with: .color(t.mark), lineWidth: sw)
                case .freed:
                    let gone = TileLayout.emptied(position, of: seg.count, at: emptied)
                    if gone < 1 { ctx.fill(shape, with: .color(t.mark.opacity(1 - gone))) }
                    guard gone > 0 else { continue }
                    let inner = Path(roundedRect: rect.insetBy(dx: 0.6, dy: 0.6), cornerRadius: max(radius - 0.5, 0.4), style: .continuous)
                    ctx.stroke(inner, with: .color(t.accentLine.opacity(gone)), style: StrokeStyle(lineWidth: tile * 0.092, dash: [tile * 0.17, tile * 0.17]))
                }
            }
        }
    }
}

/// The band of light that crosses the tiles while a scan runs.
private struct SweepBand: View {
    @Environment(\.theme) private var t
    @Environment(\.stillMoment) private var still
    @State private var moving = false

    var body: some View {
        GeometryReader { geo in
            let w: CGFloat = 240
            LinearGradient(
                stops: [
                    .init(color: t.mark.opacity(0), location: 0), .init(color: t.mark.opacity(0.16), location: 0.78),
                    .init(color: t.mark.opacity(0.5), location: 1),
                ], startPoint: .leading, endPoint: .trailing
            )
            .frame(width: w)
            .overlay(alignment: .trailing) { Rectangle().fill(t.mark).frame(width: 1.5) }
            .offset(x: still.map { -w + (geo.size.width + w) * $0.sweep } ?? (moving ? geo.size.width : -w))
            .onAppear {
                guard still == nil else { return }
                withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 2.6).repeatForever(autoreverses: false)) { moving = true }
            }
        }
    }
}

/// A square that shows what a tile state looks like, for legends.
public struct Swatch: View {
    @Environment(\.theme) private var t
    let kind: TileKind
    let size: CGFloat

    public init(_ kind: TileKind, size: CGFloat = 11) {
        self.kind = kind
        self.size = size
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        Group {
            switch kind {
            case .keep: shape.fill(t.keep)
            case .safe: shape.fill(t.mark)
            case .free: shape.fill(t.free)
            case .pending: shape.fill(t.keep4)
            case .review: shape.fill(t.accentSoft).overlay(shape.strokeBorder(t.mark, lineWidth: 1.4))
            case .freed: shape.strokeBorder(t.accentLine, style: StrokeStyle(lineWidth: 1.2, dash: [2.2, 2.2]))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

public struct LegendItem: Identifiable, Sendable {
    public let id: String
    public let kind: TileKind
    public let name: String
    public let value: String

    public init(_ kind: TileKind, _ name: String, _ value: String) {
        self.id = name
        self.kind = kind
        self.name = name
        self.value = value
    }
}

/// The key under a tile map.
public struct Legend: View {
    @Environment(\.theme) private var t
    let items: [LegendItem]
    let note: String

    public init(_ items: [LegendItem], note: String) {
        self.items = items
        self.note = note
    }

    public var body: some View {
        HStack(spacing: 22) {
            ForEach(items) { item in
                HStack(spacing: 7) {
                    Swatch(item.kind)
                    Text(item.name).foregroundStyle(t.ink2)
                    Text(item.value).foregroundStyle(t.ink3).tabular()
                }
            }
            Spacer(minLength: 0)
            Text(note).foregroundStyle(t.ink3)
        }
        .font(.sb(12))
        .lineLimit(1)
        .frame(height: 20)
    }
}
