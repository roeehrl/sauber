import SwiftUI

/// Sauber's app mark: a graphite squircle holding a grid of tiles with one diagonal wiped
/// clean. Tiles above the diagonal are still in use, the diagonal is mint, and the tiles
/// below it are already clear.
///
/// The mark is the app's face, so its colours are its own and do not follow the theme: it
/// looks the same in a dark and in a light window.
public struct AppMark: View {
    let size: CGFloat
    let tiles: Int

    /// - Parameters:
    ///   - size: The side of the mark in points.
    ///   - tiles: Tiles along one side. Five everywhere, three for a mark of 16 points,
    ///     where five would blur.
    public init(size: CGFloat = 64, tiles: Int = 5) {
        self.size = size
        self.tiles = max(tiles, 2)
    }

    private static let groundTop = Color.hex(0x2B3036)
    private static let groundBottom = Color.hex(0x131517)
    private static let edge = Color.white.opacity(0.12)
    private static let inUse = Color.hex(0x56606A)
    private static let mint = Color.hex(0x3EDDB8)
    private static let cleared = Color.white.opacity(0.10)

    public var body: some View {
        Canvas { ctx, canvas in
            let side = min(canvas.width, canvas.height)
            let corner = side * 0.225
            let ground = Path(
                roundedRect: CGRect(x: 0, y: 0, width: side, height: side), cornerRadius: corner, style: .continuous)
            ctx.fill(ground, with: .linearGradient(
                Gradient(colors: [Self.groundTop, Self.groundBottom]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: side)))
            // A hairline just inside the edge lifts the mark off a dark background.
            let rim = Path(
                roundedRect: CGRect(x: 0.5, y: 0.5, width: side - 1, height: side - 1),
                cornerRadius: max(corner - 0.5, 0), style: .continuous)
            ctx.stroke(rim, with: .color(Self.edge), lineWidth: 1)

            let n = tiles
            let pad = side * 0.175
            let gap = side * (n == 5 ? 0.034 : 0.05)
            let tile = (side - 2 * pad - CGFloat(n - 1) * gap) / CGFloat(n)
            let radius = tile * 0.26
            for row in 0..<n {
                for column in 0..<n {
                    let rect = CGRect(
                        x: pad + CGFloat(column) * (tile + gap), y: pad + CGFloat(row) * (tile + gap),
                        width: tile, height: tile)
                    let diagonal = row + column
                    let fill = diagonal < n - 1 ? Self.inUse : diagonal == n - 1 ? Self.mint : Self.cleared
                    ctx.fill(Path(roundedRect: rect, cornerRadius: radius, style: .continuous), with: .color(fill))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Sauber")
        .accessibilityAddTraits(.isImage)
    }
}
