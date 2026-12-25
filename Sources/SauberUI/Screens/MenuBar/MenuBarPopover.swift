import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real menu bar popover.

/// What opens from Sauber's icon in the menu bar.
public struct MenuBarPopover: View {
    @Environment(AppModel.self) private var app

    public static let width: CGFloat = 344

    public init() {}

    public var body: some View {
        Themed(appearance: app.settings.value.appearance) {
            VStack(alignment: .leading, spacing: 14) {
                Text(app.volume.name).font(.sb(13.5, .semibold))
                Text("\(Fmt.size(app.volume.freeBytes)) free of \(Fmt.size(app.volume.totalBytes))").font(.sb(12))
            }
            .padding(16)
            .frame(width: Self.width, alignment: .leading)
        }
    }
}

/// Sauber's mark for the menu bar: nine tiles with a cleared corner.
public struct MenuBarGlyph: View {
    let size: CGFloat

    public init(size: CGFloat = 16) {
        self.size = size
    }

    public var body: some View {
        Canvas { ctx, s in
            let gap = s.width * 0.09
            let tile = (s.width - 2 * gap) / 3
            for r in 0..<3 {
                for c in 0..<3 {
                    let rect = CGRect(x: CGFloat(c) * (tile + gap), y: CGFloat(r) * (tile + gap), width: tile, height: tile)
                    ctx.opacity = r + c <= 2 ? 1 : 0.32
                    ctx.fill(Path(roundedRect: rect, cornerRadius: tile * 0.26), with: .foreground)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Sauber")
    }
}
