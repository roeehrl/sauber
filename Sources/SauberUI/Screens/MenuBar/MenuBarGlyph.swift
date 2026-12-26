import AppKit
import SauberCore
import SwiftUI

/// Sauber's mark for the menu bar: nine tiles with a cleared corner. The six tiles on and
/// above the diagonal are solid, the three below it are faint.
///
/// It is drawn as a template image, because the menu bar only shows images and text and
/// colours a template itself: light on a dark bar, dark on a light one.
public struct MenuBarGlyph: View {
    let size: CGFloat

    public init(size: CGFloat = 16) {
        self.size = size
    }

    public var body: some View {
        Image(nsImage: Self.image(size: size))
            .renderingMode(.template)
            .accessibilityLabel("Sauber")
    }

    /// The glyph as an image that takes the colour of where it is shown. AppKit calls the
    /// drawing code whenever it needs the image at a new scale, and does not promise to do
    /// that on the main thread, so neither may be tied to it.
    public nonisolated static func image(size: CGFloat = 16) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let side = min(rect.width, rect.height)
            let gap = side * 0.09
            let tile = (side - 2 * gap) / 3
            for row in 0..<3 {
                for column in 0..<3 {
                    let frame = NSRect(
                        x: CGFloat(column) * (tile + gap), y: CGFloat(row) * (tile + gap), width: tile, height: tile)
                    NSColor.black.withAlphaComponent(row + column <= 2 ? 1 : 0.32).setFill()
                    NSBezierPath(roundedRect: frame, xRadius: tile * 0.26, yRadius: tile * 0.26).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Sauber"
        return image
    }
}

/// What sits in the menu bar: the glyph, and beside it the free space when Settings, Menu
/// Bar asks for that.
public struct MenuBarLabel: View {
    @Environment(AppModel.self) private var app

    public init() {}

    public var body: some View {
        if app.settings.value.menuBarShowsFreeSpace {
            HStack(spacing: 4) {
                MenuBarGlyph(size: 16)
                Text(Fmt.size(app.volume.freeBytes, app.units)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Sauber, \(Fmt.size(app.volume.freeBytes, app.units)) free")
        } else {
            MenuBarGlyph(size: 16)
        }
    }
}
