import CoreGraphics
import Darwin
import Foundation
import ImageIO
@testable import SauberCore

/// A stand-in home folder in the temporary directory, for the Large & Old Files and
/// Duplicates tests. Everything a test creates is below it, and `remove()` takes it away.
struct FilesFixture {
    let base: URL
    let home: URL
    let context: AppContext
    /// "Now" for the scanners: the moment the fixture was made.
    let now: Date

    init() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("sauber-files-\(UUID().uuidString)")
        home = base.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        now = Date()
        context = AppContext.fixture(home: home)
    }

    func remove() {
        try? FileManager.default.removeItem(at: base)
    }

    func url(_ relative: String) -> URL {
        home.appendingPathComponent(relative)
    }

    /// Writes a file below home, making its folders. `seed` decides the bytes, so two files
    /// with the same seed and size are identical and two with different seeds are not.
    @discardableResult
    func write(_ relative: String, bytes: Int, seed: UInt64 = 1) throws -> URL {
        try write(relative, data: Self.bytes(bytes, seed: seed))
    }

    @discardableResult
    func write(_ relative: String, data: Data) throws -> URL {
        let file = url(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }

    /// Sets when a file was last read and last changed, as so many days before now.
    func age(_ relative: String, openedDaysAgo: Double, changedDaysAgo: Double) {
        let opened = now.addingTimeInterval(-openedDaysAgo * 86_400).timeIntervalSince1970
        let changed = now.addingTimeInterval(-changedDaysAgo * 86_400).timeIntervalSince1970
        var times = [
            timeval(tv_sec: Int(opened), tv_usec: 0),
            timeval(tv_sec: Int(changed), tv_usec: 0),
        ]
        _ = utimes(url(relative).path, &times)
    }

    /// Sets a file's creation date, as so many days before now.
    func setCreated(_ relative: String, daysAgo: Double) throws {
        try FileManager.default.setAttributes(
            [.creationDate: now.addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: url(relative).path)
    }

    /// Bytes that look random but are the same for the same seed.
    static func bytes(_ count: Int, seed: UInt64) -> Data {
        var state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678_9ABC_DEF1
        var data = Data(capacity: count)
        while data.count < count {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            withUnsafeBytes(of: state) { data.append(contentsOf: $0.prefix(min(8, count - data.count))) }
        }
        return data
    }

    /// Signals that say nothing, so only the dates on the files themselves count.
    static let noSignals = LargeFilesScanner.Signals(lastUsed: { _ in nil }, added: { _ in nil })

    // MARK: - Pictures

    /// A picture with enough going on in it for Vision to tell it from another: bands of
    /// colour, a few shapes, and fine grain so the file is not tiny. `subject` changes what
    /// is drawn; the same subject always gives the same picture.
    static func picture(subject: Int, width: Int = 1200, height: Int = 800) -> CGImage? {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        var state = UInt64(subject) &* 0x9E37_79B9_7F4A_7C15 &+ 7
        func next() -> CGFloat {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return CGFloat(state % 10_000) / 10_000
        }
        // Background bands.
        let bands = 4 + subject % 3
        for band in 0..<bands {
            context.setFillColor(red: next(), green: next(), blue: next(), alpha: 1)
            if subject % 2 == 0 {
                context.fill(CGRect(x: 0, y: height * band / bands, width: width, height: height / bands + 1))
            } else {
                context.fill(CGRect(x: width * band / bands, y: 0, width: width / bands + 1, height: height))
            }
        }
        // Shapes.
        for shape in 0..<(6 + subject % 5) {
            context.setFillColor(red: next(), green: next(), blue: next(), alpha: 0.9)
            let rect = CGRect(
                x: next() * CGFloat(width) * 0.8, y: next() * CGFloat(height) * 0.8,
                width: 60 + next() * CGFloat(width) * 0.3, height: 60 + next() * CGFloat(height) * 0.3)
            if (shape + subject) % 2 == 0 { context.fillEllipse(in: rect) } else { context.fill(rect) }
        }
        // Grain.
        for _ in 0..<20_000 {
            context.setFillColor(red: next(), green: next(), blue: next(), alpha: 0.35)
            context.fill(CGRect(x: next() * CGFloat(width), y: next() * CGFloat(height), width: 3, height: 3))
        }
        return context.makeImage()
    }

    /// Saves a picture as PNG, or as JPEG at the given quality, scaled to `scale`.
    static func encode(_ image: CGImage, type: String, scale: CGFloat = 1, quality: CGFloat = 0.9) -> Data? {
        var output = image
        if scale != 1 {
            let (w, h) = (Int(CGFloat(image.width) * scale), Int(CGFloat(image.height) * scale))
            guard let context = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let scaled = context.makeImage() else { return nil }
            output = scaled
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, output, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
