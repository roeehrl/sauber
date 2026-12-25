#!/usr/bin/env swift
// Draws Sauber's app icon and writes packaging/AppIcon.icns.
//
//   swift scripts/make-icon.swift
//
// The icon is a graphite tile with a 5 × 5 grid of small tiles: slate above the diagonal,
// one mint diagonal, faint below it. The disk, with one stroke wiped clean.

import AppKit
import CoreGraphics
import Foundation

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// One size of the icon. `pixels` is the side of the canvas; the tile sits inside it with
/// the margin macOS icons keep.
func draw(pixels: Int) -> CGImage {
    let side = CGFloat(pixels)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // The body takes 824 of 1024 points, as Apple's template does.
    let body = side * 824 / 1024
    let origin = (side - body) / 2
    let rect = CGRect(x: origin, y: origin, width: body, height: body)
    let radius = body * 0.225
    let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // A soft shadow under the tile.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.012), blur: side * 0.03, color: color(0x000000, 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(color(0x1A1D20))
    ctx.fillPath()
    ctx.restoreGState()

    // The graphite ground, lighter at the top.
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [color(0x2B3036), color(0x131517)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: [])
    ctx.restoreGState()

    // A hairline edge.
    ctx.addPath(shape)
    ctx.setStrokeColor(color(0xFFFFFF, 0.12))
    ctx.setLineWidth(max(side / 512, 0.5))
    ctx.strokePath()

    // The tiles. Row 0 is the top row.
    let n = 5
    let pad = body * 0.175
    let gap = body * 0.034
    let tile = (body - 2 * pad - CGFloat(n - 1) * gap) / CGFloat(n)
    let tileRadius = tile * 0.26
    for row in 0..<n {
        for col in 0..<n {
            let d = row + col
            let fill = d < n - 1 ? color(0x56606A) : d == n - 1 ? color(0x3EDDB8) : color(0xFFFFFF, 0.10)
            let x = rect.minX + pad + CGFloat(col) * (tile + gap)
            let y = rect.maxY - pad - tile - CGFloat(row) * (tile + gap)
            let path = CGPath(
                roundedRect: CGRect(x: x, y: y, width: tile, height: tile), cornerWidth: tileRadius,
                cornerHeight: tileRadius, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(fill)
            ctx.fillPath()
        }
    }
    return ctx.makeImage()!
}

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("Sauber-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset) }

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let image = draw(pixels: points * scale)
    let rep = NSBitmapImageRep(cgImage: image)
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
}

let out = root.appendingPathComponent("packaging/AppIcon.icns")
try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", "-o", out.path, iconset.path]
try tool.run()
tool.waitUntilExit()
guard tool.terminationStatus == 0 else {
    FileHandle.standardError.write(Data("iconutil failed\n".utf8))
    exit(1)
}
print("wrote \(out.path)")
