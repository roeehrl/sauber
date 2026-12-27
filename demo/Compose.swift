// Puts the pictures that the app draws of itself (`Sauber --snapshot`, `Sauber --film`) into a
// window frame, and cuts the films from them. Nothing here is recorded from a screen.
//
//   Compose still <in.png> <out.png> <width> dark|light       one framed window, transparent around it
//   Compose crop <in.png> <out.png> <x> <y> <w> <h> <width>   a part of a window, in points
//   Compose card <in.png> <icon.png> <out.png> <w> <h>        the picture that links show
//   Compose film hero|hero-wide|story|story-voice <frames> <icon.png> dark|light <size|frame>
//
// A film goes to standard output as raw BGRA pictures for ffmpeg. With `size` it only says how
// big they are. demo/make.sh runs all of it.
import AppKit

// MARK: - Drawing

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let windowSize = CGSize(width: 1280, height: 820)   // in points; the pictures have twice as many pixels

func rgb(_ v: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    let c = [16, 8, 0].map { CGFloat((v >> $0) & 0xFF) / 255 }
    return CGColor(colorSpace: space, components: c + [alpha])!
}

struct Look {
    let dark: Bool
    var ink: UInt32 { dark ? 0xF1F3F4 : 0x14181C }
    var grey: UInt32 { dark ? 0x8D959E : 0x616B76 }
    var mint: UInt32 { dark ? 0x3EDDB8 : 0x0B7F6D }
    /// The colour of a GitHub page, so that a film has no visible edge there.
    var ground: UInt32 { dark ? 0x0D1117 : 0xFFFFFF }
}

/// A picture to draw on, with y from the top.
final class Canvas {
    let cg: CGContext
    let size: CGSize

    init(_ size: CGSize, scale: CGFloat = 1) {
        self.size = size
        cg = CGContext(
            data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()),
            bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        cg.translateBy(x: 0, y: CGFloat(cg.height))
        cg.scaleBy(x: scale, y: -scale)
        cg.interpolationQuality = .high
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    }

    func image(_ image: CGImage, in r: CGRect) {
        cg.saveGState()
        cg.translateBy(x: r.minX, y: r.maxY)
        cg.scaleBy(x: 1, y: -1)
        cg.draw(image, in: CGRect(origin: .zero, size: r.size))
        cg.restoreGState()
    }

    func fill(_ r: CGRect, _ color: CGColor) {
        cg.setFillColor(color)
        cg.fill(r)
    }

    /// A window with its three buttons and its shadow; `s` is the size of a point.
    func window(_ picture: CGImage, at origin: CGPoint, _ s: CGFloat, _ look: Look) {
        let r = CGRect(origin: origin, size: CGSize(width: windowSize.width * s, height: windowSize.height * s))
        let shape = CGPath(roundedRect: r, cornerWidth: 20 * s, cornerHeight: 20 * s, transform: nil)
        cg.saveGState()
        // Shadows do not follow the transform: they are in pixels, and up is positive.
        let pixel = abs(cg.ctm.a)
        cg.setShadow(offset: CGSize(width: 0, height: -12 * s * pixel), blur: 34 * s * pixel, color: rgb(0, look.dark ? 0.55 : 0.26))
        cg.addPath(shape)
        cg.setFillColor(rgb(look.dark ? 0x101214 : 0xF3F4F6))
        cg.fillPath()
        cg.restoreGState()
        cg.saveGState()
        cg.addPath(shape)
        cg.clip()
        image(picture, in: r)
        for (i, color) in [UInt32(0xFF5F57), 0xFEBC2E, 0x28C840].enumerated() {
            cg.setFillColor(rgb(color))
            let left = r.minX + (22 + CGFloat(i) * 20) * s
            cg.fillEllipse(in: CGRect(x: left, y: r.minY + 22 * s, width: 12 * s, height: 12 * s))
        }
        cg.restoreGState()
        cg.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5 * s, dy: 0.5 * s), cornerWidth: 19.5 * s, cornerHeight: 19.5 * s, transform: nil))
        cg.setStrokeColor(look.dark ? rgb(0xFFFFFF, 0.16) : rgb(0, 0.14))
        cg.setLineWidth(s)
        cg.strokePath()
    }

    /// Draws text and says how high it is. `x` is the left edge, or the middle.
    @discardableResult
    func text(_ words: String, size: CGFloat, _ weight: NSFont.Weight, _ color: CGColor, x: CGFloat, y: CGFloat,
              width: CGFloat = 4000, centred: Bool = false, kern: CGFloat = 0) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.alignment = centred ? .center : .left
        style.lineHeightMultiple = 1.04
        let line = NSAttributedString(string: words, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(cgColor: color)!,
            .paragraphStyle: style, .kern: kern,
        ])
        let height = line.boundingRect(with: CGSize(width: width, height: 4000), options: .usesLineFragmentOrigin).height
        line.draw(with: CGRect(x: centred ? x - width / 2 : x, y: y, width: width, height: height), options: .usesLineFragmentOrigin)
        return height
    }

    func save(to path: String) throws {
        let data = NSBitmapImageRep(cgImage: cg.makeImage()!).representation(using: .png, properties: [:])!
        try data.write(to: URL(fileURLWithPath: path))
    }
}

func load(_ path: String) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { fail("cannot read \(path)") }
    return image
}

func fail(_ words: String) -> Never {
    FileHandle.standardError.write(Data((words + "\n").utf8))
    exit(1)
}

// MARK: - Films

func ease(_ x: Double) -> Double {
    let t = min(max(x, 0), 1)
    return t * t * (3 - 2 * t)
}

/// Where the camera looks: the point of the window in the middle, and how near.
struct View { var x = 640.0, y = 410.0, zoom = 1.0 }

struct Film {
    /// In points, and how many pixels a point has.
    var size: CGSize
    var scale: CGFloat
    /// The size of a point of the window, before any zoom, and the height of the strip below for the words.
    var windowScale: CGFloat
    var strip: CGFloat
    var textSize: CGFloat
    var seconds: Double
    /// From when on which picture is seen; the picture may depend on the time since then.
    var screens: [(at: Double, picture: (Double) -> String)] = []
    var views: [(at: Double, view: View)] = []
    var pointer: [(at: Double, x: Double, y: Double)] = []
    var clicks: [Double] = []
    var captions: [(from: Double, to: Double, words: String)] = []
    /// While the scan runs faster than it does on a Mac.
    var shortened: ClosedRange<Double> = 0...0
    /// When the picture goes dark for a moment, because another Mac comes next.
    var dips: [Double] = []
    var endCard: Double?
    /// The film fades back to its first picture.
    var loops = false

    static let rate = 30.0

    func view(at t: Double) -> View {
        guard let next = views.firstIndex(where: { $0.at > t }) else { return views.last?.view ?? View() }
        guard next > 0 else { return views[0].view }
        let a = views[next - 1], b = views[next], k = ease((t - a.at) / (b.at - a.at))
        return View(x: a.view.x + (b.view.x - a.view.x) * k, y: a.view.y + (b.view.y - a.view.y) * k,
                    zoom: a.view.zoom + (b.view.zoom - a.view.zoom) * k)
    }

    func pointer(at t: Double) -> CGPoint? {
        guard let first = pointer.first, t >= first.at else { return nil }
        guard let next = pointer.firstIndex(where: { $0.at > t }) else { return pointer.last.map { CGPoint(x: $0.x, y: $0.y) } }
        let a = pointer[next - 1], b = pointer[next], k = ease((t - a.at) / (b.at - a.at))
        return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
    }

    func draw(_ t: Double, on c: Canvas, _ look: Look, pictures: (String) -> CGImage, icon: CGImage) {
        c.fill(CGRect(origin: .zero, size: size), rgb(look.ground))
        let stage = CGPoint(x: size.width / 2, y: (size.height - strip) / 2 + 6)
        let v = view(at: t), s = windowScale * v.zoom
        let origin = CGPoint(x: stage.x - v.x * s, y: stage.y - v.y * s)
        if let screen = screens.last(where: { $0.at <= t }) {
            c.window(pictures(screen.picture(t - screen.at)), at: origin, s, look)
        }
        if let p = pointer(at: t) {
            draw(pointer: CGPoint(x: origin.x + p.x * s, y: origin.y + p.y * s), t, on: c, look)
        }
        for dip in dips where abs(t - dip) < 0.3 {
            c.fill(CGRect(origin: .zero, size: size), rgb(look.ground, 1 - ease(abs(t - dip) / 0.3)))
        }
        // The strip for the words, with a soft edge for a window that is seen from near.
        let top = size.height - strip
        c.fill(CGRect(x: 0, y: top, width: size.width, height: strip), rgb(look.ground))
        let fade = CGGradient(colorsSpace: space, colors: [rgb(look.ground, 0), rgb(look.ground)] as CFArray, locations: [0, 1])!
        if v.zoom > 1.02 { c.cg.drawLinearGradient(fade, start: CGPoint(x: 0, y: top - 26), end: CGPoint(x: 0, y: top), options: []) }
        for caption in captions where t >= caption.from && t < caption.to {
            let alpha = min(ease((t - caption.from) / 0.25), ease((caption.to - t) / 0.2))
            let width = size.width - 2 * strip
            let probe = NSAttributedString(string: caption.words, attributes: [.font: NSFont.systemFont(ofSize: textSize, weight: .semibold)])
                .boundingRect(with: CGSize(width: width, height: 4000), options: .usesLineFragmentOrigin).height
            c.text(caption.words, size: textSize, .semibold, rgb(look.ink, alpha), x: size.width / 2, y: top + (strip - probe) / 2 - 4,
                   width: width, centred: true, kern: -0.3)
        }
        if shortened.contains(t), shortened.upperBound > 0 {
            c.text("scan shortened", size: textSize * 0.5, .medium, rgb(look.grey), x: size.width - textSize * 4.9, y: top + strip / 2 - textSize * 0.38)
        }
        if let endCard, t >= endCard { drawEnd(ease((t - endCard) / 0.45), on: c, look, icon) }
    }

    private func draw(pointer p: CGPoint, _ t: Double, on c: Canvas, _ look: Look) {
        let u = windowScale * 1.5
        for click in clicks where t >= click && t < click + 0.4 {
            let k = (t - click) / 0.4, radius = (6 + 20 * ease(k)) * u
            c.cg.setStrokeColor(rgb(look.mint, 0.9 * (1 - k)))
            c.cg.setLineWidth(2 * u)
            c.cg.strokeEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius))
        }
        let pressed = clicks.contains { abs(t - $0) < 0.08 }
        let k = u * (pressed ? 0.88 : 1)
        let arrow = CGMutablePath()
        let corners: [(CGFloat, CGFloat)] = [(0, 0), (0, 17), (3.9, 13.4), (6.5, 19.3), (9.3, 18.1), (6.8, 12.3), (12.2, 12.1)]
        arrow.addLines(between: corners.map { CGPoint(x: p.x + $0.0 * k, y: p.y + $0.1 * k) })
        arrow.closeSubpath()
        c.cg.saveGState()
        c.cg.setShadow(offset: CGSize(width: 0, height: -2), blur: 5, color: rgb(0, 0.4))
        c.cg.addPath(arrow)
        c.cg.setStrokeColor(rgb(0xFFFFFF))
        c.cg.setLineWidth(2.6 * k)
        c.cg.setLineJoin(.round)
        c.cg.strokePath()
        c.cg.restoreGState()
        c.cg.addPath(arrow)
        c.cg.setFillColor(rgb(0x000000))
        c.cg.fillPath()
    }

    private func drawEnd(_ alpha: Double, on c: Canvas, _ look: Look, _ icon: CGImage) {
        c.cg.saveGState()
        c.cg.setAlpha(alpha)
        c.cg.beginTransparencyLayer(auxiliaryInfo: nil)
        c.fill(CGRect(origin: .zero, size: size), rgb(look.ground))
        let x = size.width / 2, y = size.height / 2
        c.image(icon, in: CGRect(x: x - 90, y: y - 260, width: 180, height: 180))
        c.text("Sauber", size: 104, .semibold, rgb(look.ink), x: x, y: y - 74, width: 1600, centred: true, kern: -4)
        c.text("See what’s filling your Mac", size: 46, .medium, rgb(look.ink), x: x, y: y + 66, width: 1600, centred: true, kern: -0.6)
        c.text("Free and open source  ·  macOS 15 or later, Apple silicon and Intel", size: 30, .regular, rgb(look.grey), x: x, y: y + 142, width: 1600, centred: true)
        c.cg.endTransparencyLayer()
        c.cg.restoreGState()
    }
}

/// The scan has 150 pictures; `seconds` is how long the film gives it.
func scan(_ seconds: Double) -> (Double) -> String {
    { String(format: "scan-%03d", min(Int($0 / seconds * 150), 149)) }
}
/// The clean has 27 pictures.
func cleaning(_ seconds: Double) -> (Double) -> String {
    { String(format: "cleaning-%03d", min(Int($0 / seconds * 27 + 0.01), 26)) }
}
func done(_ t: Double) -> String { String(format: "done-%03d", min(Int(t * 30 + 0.01), 27)) }
func still(_ name: String) -> (Double) -> String { { _ in name } }

/// 15 seconds for the top of the README, and in the 16:10 of the site's pictures.
func hero(wide: Bool = false) -> Film {
    var f = wide
        ? Film(size: CGSize(width: 1600, height: 1000), scale: 1, windowScale: 1.02, strip: 116, textSize: 39, seconds: 15)
        : Film(size: CGSize(width: 1360, height: 972), scale: 1760 / 1360, windowScale: 1, strip: 104, textSize: 36, seconds: 15)
    let near = View(x: 945, y: 352, zoom: 1.8)
    f.screens = [
        (0, still("ready")), (2.3, scan(3.7)), (6.0, still("results")), (8.5, still("logs")), (9.05, still("why")),
        (11.75, still("results")), (12.35, cleaning(0.6)), (12.95, done),
    ]
    f.views = [(9.2, View()), (9.9, near), (11.0, near), (11.55, View())]
    f.pointer = [
        (0, 760, 560), (0.7, 760, 560), (2.0, 1155, 158), (2.6, 1155, 158), (3.4, 1010, 700), (7.4, 1010, 700), (8.3, 803, 602),
        (8.5, 803, 602), (8.95, 353, 189), (9.2, 353, 189), (9.8, 700, 520), (11.05, 700, 520), (11.65, 84, 72), (11.8, 84, 72),
        (12.3, 1172, 789), (13.0, 1172, 789), (13.7, 1010, 700), (15, 1010, 700),
    ]
    f.clicks = [2.25, 8.45, 9.0, 11.7, 12.32]
    f.captions = [
        (-1, 2.4, "Your Mac is filling up. With what?"), (2.5, 5.95, "Sauber looks at the whole disk"),
        (6.05, 8.55, "28.4 GB is safe to clear"), (8.65, 11.6, "It says why, in plain words"),
        (11.7, 16, "Clean, and the space is back"),
    ]
    f.shortened = 2.3...6.0
    f.loops = true
    return f
}

/// 65 seconds for the site and for posts: a Mac that is full, then one where coding agents work, then an agent that cleans.
func story(voice: Bool) -> Film {
    var f = Film(size: CGSize(width: 1920, height: 1080), scale: 1, windowScale: 1.1, strip: 124, textSize: 42, seconds: 65.2)
    let tiles = View(x: 905, y: 330, zoom: 1.75), legend = View(x: 640, y: 440, zoom: 1.3)
    let why = View(x: 930, y: 336, zoom: 2.0), own = View(x: 560, y: 400, zoom: 1.45), result = View(x: 860, y: 320, zoom: 1.4)
    let found = View(x: 660, y: 250, zoom: 1.35), worktrees = View(x: 512, y: 622, zoom: 1.85), builds = View(x: 1004, y: 432, zoom: 1.85)
    let caches = View(x: 512, y: 306, zoom: 1.7), stays = View(x: 512, y: 250, zoom: 1.85)
    let agent = View(x: 745, y: 215, zoom: 1.55), stop = View(x: 900, y: 185, zoom: 2.0)
    f.screens = [
        (0, still("ready")), (5, scan(5)), (10, still("results")), (15.9, still("logs")), (17, still("why")),
        (22.6, still("own")), (24.5, still("own-ticked")),
        // Unticked again, or the Overview would count it.
        (26.0, still("own")), (27.4, still("results")), (28.4, cleaning(0.9)), (29.3, done),
        (31.0, still("developer")), (47.35, still("developer-done")),
        (50.7, still("agent-looks")), (53.6, still("agent-shows")), (56.7, still("agent-done")),
    ]
    f.views = [
        (10.8, View()), (11.7, tiles), (12.8, tiles), (13.6, legend), (14.5, legend), (15.2, View()),
        (17.3, View()), (18.2, why), (21.3, why), (22.1, View()), (22.9, View()), (23.8, own), (26.2, own), (27.0, View()),
        (29.1, View()), (29.9, result), (31.0, result), (31.01, View()),
        (33.4, View()), (34.3, found), (36.0, found), (36.9, worktrees), (38.6, worktrees), (39.3, builds), (40.8, builds), (41.5, caches),
        (43.6, caches), (44.4, worktrees), (45.9, worktrees), (46.7, View()), (47.6, View()), (48.4, stays), (50.7, stays), (50.71, View()),
        (51.3, View()), (52.3, agent), (57.7, agent), (58.5, stop),
    ]
    f.pointer = [
        (0, 720, 600), (2.6, 720, 600), (4.6, 1155, 158), (5.4, 1155, 158), (6.6, 1010, 700), (14.6, 1010, 700), (15.7, 803, 602),
        (16.1, 803, 602), (16.8, 353, 189), (17.3, 353, 189), (18.0, 640, 560), (21.4, 640, 560), (22.4, 105, 179), (22.9, 105, 179),
        (24.1, 295, 406), (24.7, 295, 406), (25.2, 380, 500), (25.4, 380, 500), (25.8, 295, 406), (26.2, 295, 406), (27.2, 84, 72), (27.5, 84, 72), (28.2, 1172, 789),
        (29.2, 1172, 789), (30.2, 900, 700), (31.0, 900, 700),
        (31.01, 1010, 770), (45.9, 1010, 770), (47.1, 1172, 782), (47.7, 1172, 782), (48.6, 800, 440),
        // No pointer from here: the agent does it.
        (50.7, 800, 440), (50.71, -9000, -9000),
    ]
    f.clicks = [4.95, 15.85, 16.95, 22.55, 24.45, 25.95, 27.35, 28.35, 47.25]
    f.captions = voice ? [
        (-1, 4.9, "Your Mac says the disk is almost full.\nIt doesn’t say with what."),
        (5.05, 9.95, "Sauber looks, and only reads.\nEvery tile is a piece of your disk."),
        (10.05, 14.95, "The bright ones are safe to clear.\nThe outlined ones are worth a look."),
        (15.05, 21.95, "Open any item, and it says why it can go,\nand what happens when it does."),
        (22.05, 26.95, "Your own old files are your call.\nThey go to the Trash."),
        (27.05, 30.8, "Choose Clean, and the space is yours again."),
        (31.2, 36.5, "Do you work with AI coding agents?\nThey build fast, and they leave a lot behind."),
        (36.6, 44.2, "A worktree for every task. Build folders in every worktree.\nCaches, logs, forgotten containers."),
        (44.3, 50.5, "Sauber finds the worktrees that are already merged,\nand clears them away. Unsaved work stays."),
        (50.9, 56.6, "Or let your agent clean up after itself.\nSauber has an MCP server built in."),
        (56.7, 60.1, "You see what it does,\nand you can stop it at any time."),
    ] : [
        (-1, 4.9, "Disk almost full. But with what?"), (5.05, 9.95, "A scan only reads"),
        (10.05, 14.95, "Bright: safe to clear. Outlined: worth a look"), (15.05, 21.95, "Every item says why it can go"),
        (22.05, 26.95, "Your own files are your call"), (28.7, 30.8, "28.4 GB back"),
        (31.2, 36.5, "Coding agents build fast, and leave a lot behind"), (36.6, 38.8, "A worktree for every task"),
        (38.9, 41.1, "Build folders in every worktree"), (41.2, 44.2, "Caches, logs, forgotten containers"),
        (44.3, 47.3, "Merged worktrees can go"), (47.4, 50.5, "Unsaved work stays"),
        (50.9, 53.8, "Or let your agent clean up after itself"), (53.9, 56.6, "Sauber has an MCP server built in"),
        (56.7, 60.1, "You see what it does, and can stop it"),
    ]
    f.shortened = 5...10
    f.dips = [31.0, 50.7]
    f.endCard = 60.2
    return f
}

// MARK: - Commands

let args = Array(CommandLine.arguments.dropFirst())
func number(_ i: Int) -> CGFloat {
    guard i < args.count, let n = Double(args[i]) else { fail("argument \(i + 1) should be a number") }
    return CGFloat(n)
}
func look(_ word: String) -> Look {
    guard ["dark", "light"].contains(word) else { fail("dark or light, not \(word)") }
    return Look(dark: word == "dark")
}

switch args.first {
case "still" where args.count == 5:
    // Room for the shadow, which falls down.
    let margin = NSEdgeInsets(top: 34, left: 48, bottom: 62, right: 48)
    let size = CGSize(width: windowSize.width + margin.left + margin.right, height: windowSize.height + margin.top + margin.bottom)
    let c = Canvas(size, scale: number(3) / size.width)
    c.window(load(args[1]), at: CGPoint(x: margin.left, y: margin.top), 1, look(args[4]))
    try c.save(to: args[2])

case "crop" where args.count == 8:
    let r = CGRect(x: number(3), y: number(4), width: number(5), height: number(6))
    guard let part = load(args[1]).cropping(to: r.applying(CGAffineTransform(scaleX: 2, y: 2))) else { fail("nothing there") }
    let c = Canvas(r.size, scale: number(7) / r.width)
    c.cg.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: r.size), cornerWidth: 14, cornerHeight: 14, transform: nil))
    c.cg.clip()
    c.image(part, in: CGRect(origin: .zero, size: r.size))
    try c.save(to: args[2])

case "card" where args.count == 6:
    let w = number(4), h = number(5), look = Look(dark: true)
    let c = Canvas(CGSize(width: w, height: h))
    c.fill(CGRect(x: 0, y: 0, width: w, height: h), rgb(0x0B0E10))
    let glow = CGGradient(colorsSpace: space, colors: [rgb(look.mint, 0.17), rgb(look.mint, 0)] as CFArray, locations: [0, 1])!
    c.cg.drawRadialGradient(glow, startCenter: CGPoint(x: w * 0.8, y: h * 0.3), startRadius: 0,
                            endCenter: CGPoint(x: w * 0.8, y: h * 0.3), endRadius: 620, options: [])
    c.window(load(args[1]), at: CGPoint(x: w - 750, y: h / 2 - 254), 0.62, look)
    c.image(load(args[2]), in: CGRect(x: 60, y: h / 2 - 232, width: 116, height: 116))
    c.text("Sauber", size: 82, .semibold, rgb(look.ink), x: 64, y: h / 2 - 104, kern: -3)
    let high = c.text("See what’s filling your Mac, and clear what’s safe to clear.", size: 29, .medium, rgb(0xD5DADE), x: 66, y: h / 2 + 8, width: 370, kern: -0.4)
    c.text("Free and open source", size: 22, .medium, rgb(look.mint), x: 66, y: h / 2 + 8 + high + 24)
    c.text("macOS 15 or later,", size: 22, .regular, rgb(look.grey), x: 66, y: h / 2 + 8 + high + 54)
    c.text("Apple silicon and Intel", size: 22, .regular, rgb(look.grey), x: 66, y: h / 2 + 8 + high + 82)
    try c.save(to: args[3])

case "film" where args.count >= 5:
    let film: Film = switch args[1] {
    case "hero": hero()
    case "hero-wide": hero(wide: true)
    case "story": story(voice: false)
    case "story-voice": story(voice: true)
    default: fail("no film \(args[1])")
    }
    let look = look(args[4]), icon = load(args[3])
    let c = Canvas(film.size, scale: film.scale)
    if args.last == "size" {
        print("\(c.cg.width)x\(c.cg.height)")
        exit(0)
    }
    var last: (name: String, image: CGImage)?
    func picture(_ name: String) -> CGImage {
        if let last, last.name == name { return last.image }
        let image = load("\(args[2])/\(name).png")
        last = (name, image)
        return image
    }
    func write() {
        let row = c.cg.width * 4
        for y in 0..<c.cg.height {
            FileHandle.standardOutput.write(Data(bytes: c.cg.data! + y * c.cg.bytesPerRow, count: row))
        }
    }
    film.draw(0, on: c, look, pictures: picture, icon: icon)
    let first = c.cg.makeImage()!
    for frame in 0..<Int(film.seconds * Film.rate) {
        autoreleasepool {
            let t = Double(frame) / Film.rate
            film.draw(t, on: c, look, pictures: picture, icon: icon)
            if film.loops, t > film.seconds - 0.4 {
                c.cg.saveGState()
                c.cg.setAlpha(ease((t - film.seconds + 0.4) / 0.4))
                c.image(first, in: CGRect(origin: .zero, size: film.size))
                c.cg.restoreGState()
            }
            write()
        }
    }

default:
    fail("usage: see the top of demo/Compose.swift")
}
