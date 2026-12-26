import SauberCore
import SwiftUI

/// The treemap itself, drawn in one canvas: wells for the folders directly inside the one
/// on show, and in them blocks coloured by state. A click selects, a double click opens.
struct DiskMapTreemap: View {
    @Environment(\.theme) private var t
    @Environment(\.agentBoard) private var board

    let folder: DiskMapNode
    /// The ids that lead from `folder` to the selected block.
    let selection: [String]
    let units: ByteUnits
    /// What a screen reader says in place of the picture.
    let label: String
    let onClick: ([String]) -> Void
    let onOpen: ([String]) -> Void

    var body: some View {
        GeometryReader { geo in
            let drawing = DiskMapLayout.drawing(of: folder, in: geo.size)
            Canvas { ctx, _ in
                draw(drawing, in: &ctx)
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture(count: 2)
                    .onEnded { tap in
                        if let path = drawing.hit(tap.location) { onOpen(path) }
                    }
                    .simultaneously(with: SpatialTapGesture(count: 1).onEnded { tap in
                        onClick(drawing.hit(tap.location) ?? [])
                    })
            )
            .overlay(alignment: .topLeading) { places(drawing) }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isImage)
    }

    /// The blocks with a name, for agents: they are drawn, so there is no view to find.
    @ViewBuilder private func places(_ drawing: DiskMapDrawing) -> some View {
        if board != nil {
            ZStack(alignment: .topLeading) {
                ForEach(Array(drawing.blocks.filter { !$0.title.isEmpty }.prefix(60).enumerated()), id: \.offset) { _, block in
                    Color.clear
                        .frame(width: max(block.rect.width, 1), height: max(block.rect.height, 1))
                        .agentPlace(.area, block.title, id: folder.node(at: block.path)?.path, value: Fmt.size(block.bytes, units))
                        .offset(x: block.rect.minX, y: block.rect.minY)
                }
            }
            .allowsHitTesting(false)
        }
    }

    // MARK: - Drawing

    private func draw(_ drawing: DiskMapDrawing, in ctx: inout GraphicsContext) {
        for block in drawing.blocks {
            switch block.look {
            case .well(let header, let showsSize):
                ctx.fill(Path(roundedRect: block.rect, cornerRadius: corner(block.radius, block.rect)), with: .color(t.well))
                if header { drawHeader(block, showsSize: showsSize, in: &ctx) }
            case .leaf(let state):
                drawLeaf(block, state, in: &ctx)
            }
        }
        // The selected block: a bright line with a soft ring around it.
        for area in drawing.outline(of: selection) {
            let ring = area.rect.insetBy(dx: -1.5, dy: -1.5)
            ctx.stroke(
                Path(roundedRect: ring, cornerRadius: area.radius + 1.5), with: .color(t.ink.opacity(0.12)), lineWidth: 3)
            let line = area.rect.insetBy(dx: 1, dy: 1)
            guard line.width > 0, line.height > 0 else { continue }
            ctx.stroke(Path(roundedRect: line, cornerRadius: corner(area.radius - 1, line)), with: .color(t.ink), lineWidth: 2)
        }
    }

    /// The name of a top-level folder on the left of its strip, its size on the right.
    private func drawHeader(_ block: DiskMapBlock, showsSize: Bool, in ctx: inout GraphicsContext) {
        let strip = CGRect(x: block.rect.minX, y: block.rect.minY, width: block.rect.width, height: 23)
        var room = strip.width - 16
        if showsSize {
            let size = ctx.resolve(
                Text(Fmt.size(block.bytes, units)).font(.sb(11.5).monospacedDigit()).foregroundStyle(t.ink3))
            ctx.draw(size, at: CGPoint(x: strip.maxX - 8, y: strip.midY), anchor: .trailing)
            room -= size.measure(in: Self.unbounded).width + 8
        }
        let name = fitted(block.title, font: .sb(11.5, .semibold), color: t.ink2, width: room, in: ctx)
        ctx.draw(name, at: CGPoint(x: strip.minX + 8, y: strip.midY), anchor: .leading)
    }

    /// A block in one state: slate to keep, outlined mint for worth a look, solid mint with
    /// dark ink for safe to clear. The name and the size are drawn only where they fit.
    private func drawLeaf(_ block: DiskMapBlock, _ state: SafetyState, in ctx: inout GraphicsContext) {
        let rect = block.rect
        let radius = corner(block.radius, rect)
        let shape = Path(roundedRect: rect, cornerRadius: radius)
        let ink: Color, quiet: Color
        switch state {
        case .safe:
            ctx.fill(shape, with: .color(t.mark))
            ink = t.accentInk
            quiet = t.accentInk
        case .review:
            ctx.fill(shape, with: .color(t.accentSoft))
            let edge = rect.insetBy(dx: 0.7, dy: 0.7)
            if edge.width > 0, edge.height > 0 {
                ctx.stroke(Path(roundedRect: edge, cornerRadius: corner(radius - 0.7, edge)), with: .color(t.mark), lineWidth: 1.4)
            }
            ink = t.ink
            quiet = t.ink2
        case .keep:
            ctx.fill(shape, with: .color(t.keep))
            ink = t.ink
            quiet = t.ink2
        }
        guard !block.title.isEmpty, rect.width >= DiskMapLayout.labelMinWidth, rect.height >= DiskMapLayout.labelMinHeight
        else { return }
        let name = fitted(block.title, font: .sb(11, .medium), color: ink, width: rect.width - 12, in: ctx)
        let size: GraphicsContext.ResolvedText? = rect.height >= DiskMapLayout.sizeLabelMinHeight
            ? ctx.resolve(Text(Fmt.size(block.bytes, units)).font(.sb(11).monospacedDigit()).foregroundStyle(quiet))
            : nil
        ctx.drawLayer { layer in
            layer.clip(to: shape)
            layer.draw(name, at: CGPoint(x: rect.minX + 6, y: rect.minY + 10.5), anchor: .leading)
            if let size { layer.draw(size, at: CGPoint(x: rect.minX + 6, y: rect.minY + 25), anchor: .leading) }
        }
    }

    private static let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: 100)

    /// A corner radius that a small rectangle can still carry.
    private func corner(_ radius: CGFloat, _ rect: CGRect) -> CGFloat {
        max(min(radius, min(rect.width, rect.height) / 2), 0)
    }

    /// A line of text that fits `width`, cut short with an ellipsis if it has to be.
    private func fitted(
        _ string: String, font: Font, color: Color, width: CGFloat, in ctx: GraphicsContext
    ) -> GraphicsContext.ResolvedText {
        func resolve(_ s: String) -> GraphicsContext.ResolvedText {
            ctx.resolve(Text(s).font(font).foregroundStyle(color))
        }
        let whole = resolve(string)
        if whole.measure(in: Self.unbounded).width <= width { return whole }
        let characters = Array(string)
        // The longest start of the text that still fits with the ellipsis after it.
        var low = 0, high = max(characters.count - 1, 0)
        while low < high {
            let middle = (low + high + 1) / 2
            if resolve(String(characters[..<middle]) + "…").measure(in: Self.unbounded).width <= width {
                low = middle
            } else {
                high = middle - 1
            }
        }
        guard low > 0 else { return resolve("") }
        let kept = String(characters[..<low]).trimmingCharacters(in: .whitespaces)
        return resolve(kept + "…")
    }
}

/// The three-part bar under a row of the list: how much of the item is kept, worth a look
/// and safe to clear. Its length is the item's size against the largest item's.
struct DiskMapStateBar: View {
    @Environment(\.theme) private var t

    let node: DiskMapNode
    /// The item's size as a share of the largest item's, 0 to 1.
    let fraction: Double

    var body: some View {
        Canvas { ctx, size in
            let parts: [(Int64, Color)] = [
                (node.keepBytes, t.keep2), (node.reviewBytes, t.accentLine), (node.safeBytes, t.mark),
            ].filter { $0.0 > 0 }
            guard !parts.isEmpty else { return }
            let widths = Self.widths(
                parts.map { Double($0.0) }, total: size.width * max(min(fraction, 1), 0.03), gap: 2, least: 2)
            var x: CGFloat = 0
            for (part, width) in zip(parts, widths) {
                let rect = CGRect(x: x, y: 0, width: width, height: size.height)
                ctx.fill(Path(roundedRect: rect, cornerRadius: min(2, width / 2)), with: .color(part.1))
                x += width + 2
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    /// Splits a length among values in proportion, with a gap between the pieces and no
    /// piece shorter than `least`.
    nonisolated static func widths(_ values: [Double], total: CGFloat, gap: CGFloat, least: CGFloat) -> [CGFloat] {
        let sum = values.reduce(0, +)
        guard sum > 0, !values.isEmpty else { return [] }
        let room = max(total - gap * CGFloat(values.count - 1), least * CGFloat(values.count))
        var widths = values.map { max(room * CGFloat($0 / sum), least) }
        // What the short pieces were given comes off the long ones.
        let over = widths.reduce(0, +) - room
        if over > 0 {
            let flexible = widths.filter { $0 > least }.reduce(0, +)
            if flexible > over {
                widths = widths.map { $0 > least ? max($0 - over * ($0 / flexible), least) : $0 }
            }
        }
        return widths
    }
}
