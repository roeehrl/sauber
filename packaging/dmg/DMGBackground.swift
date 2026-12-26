// Draws the background of the disk image's window: a light panel, the line "Drag Sauber to
// Applications", and an arrow of tiles like the ones that draw the disk in the app. They
// start slate, as what is kept, and end mint, as what was cleared.
//
//   swiftc -O packaging/dmg/DMGBackground.swift -o DMGBackground
//   ./DMGBackground <folder>   → background.png and background@2x.png
//
// The two icons are real Finder icons that dmgbuild places (settings.py). Finder writes
// their names in black over a picture, also in the dark, so the panel is always light.
// Keep the window and the places in step with settings.py.
import AppKit

let W: CGFloat = 640, H: CGFloat = 420       // the window, in points
let app = CGPoint(x: 170, y: 212)            // the middle of each icon, y from the top
let applications = CGPoint(x: 470, y: 212)

let ink: UInt32 = 0x16191C, grey: UInt32 = 0x646C74
let slate: UInt32 = 0x8A949E, mint: UInt32 = 0x3EDDB8, deepMint: UInt32 = 0x0B8468

func parts(_ v: UInt32) -> [CGFloat] { [16, 8, 0].map { CGFloat((v >> $0) & 0xFF) / 255 } }
func color(_ v: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    let c = parts(v)
    return CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: alpha)
}
func blend(_ a: UInt32, _ b: UInt32, _ t: CGFloat) -> CGColor {
    let c = zip(parts(a), parts(b)).map { $0 + ($1 - $0) * t }
    return CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
}

func draw(scale: CGFloat, to url: URL) throws {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
    rep.size = NSSize(width: W, height: H)   // 72 dpi, and 144 dpi for the Retina one
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.translateBy(x: 0, y: H)
    cg.scaleBy(x: 1, y: -1)                  // y from the top, as Finder counts
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // The panel, a faint mint glow behind the arrow, and a thin mint rule along the top.
    cg.setFillColor(color(0xF6F8F8))
    cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
    let glow = CGGradient(colorsSpace: space, colors: [color(mint, 0.20), color(mint, 0)] as CFArray, locations: [0, 1])!
    let middle = CGPoint(x: W / 2, y: app.y)
    cg.drawRadialGradient(glow, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: 300, options: [])
    cg.setFillColor(color(mint))
    cg.fill(CGRect(x: 0, y: 0, width: W, height: 4))

    func text(_ words: String, size: CGFloat, weight: NSFont.Weight, _ ink: UInt32, y: CGFloat, accent: String? = nil) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let line = NSMutableAttributedString(string: words, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(cgColor: color(ink))!,
            .paragraphStyle: style, .kern: -0.2,
        ])
        if let range = accent.flatMap({ words.range(of: $0) }) {
            line.addAttribute(.foregroundColor, value: NSColor(cgColor: color(deepMint))!, range: NSRange(range, in: words))
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        line.draw(with: CGRect(x: 40, y: y, width: W - 80, height: size * 1.6), options: [.usesLineFragmentOrigin])
        NSGraphicsContext.restoreGraphicsState()
    }
    text("Drag Sauber to Applications", size: 25, weight: .semibold, ink, y: 46, accent: "Applications")
    text("Then open it from Applications. A scan only looks; you choose what goes.", size: 13, weight: .regular, grey, y: 356)

    // The arrow: a row of tiles between the icons, and a head of the same tiles.
    let tile: CGFloat = 10, step: CGFloat = 14
    let columns = 9, last = columns - 1
    let left = middle.x - (CGFloat(last) * step + tile) / 2
    func put(_ column: Int, _ row: Int) {
        let rect = CGRect(
            x: left + CGFloat(column) * step, y: middle.y - tile / 2 + CGFloat(row) * step, width: tile, height: tile)
        cg.addPath(CGPath(roundedRect: rect, cornerWidth: 2.6, cornerHeight: 2.6, transform: nil))
        cg.setFillColor(blend(slate, 0x1FC29C, min(CGFloat(column) / CGFloat(last - 2), 1)))
        cg.fillPath()
    }
    for column in 0...last { put(column, 0) }
    for back in 1...2 {
        put(last - back, -back)
        put(last - back, back)
    }

    NSGraphicsContext.current = nil
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

let folder = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try draw(scale: 1, to: folder.appendingPathComponent("background.png"))
try draw(scale: 2, to: folder.appendingPathComponent("background@2x.png"))
