import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Vision

/// Finds photos that show the same picture: a resized copy, the same shot saved in another
/// format, an export at lower quality.
///
/// Each image is reduced to a Vision feature print, a list of 768 numbers that describes
/// what the picture shows. Two prints that lie close together belong to pictures that look
/// alike. Reads only, and only image files that are on this Mac.
enum SimilarPhotos {
    /// How close two feature prints must be to count as the same picture.
    ///
    /// The distance is the straight-line distance between the two prints (revision 2 of the
    /// request, whose prints have length 1, so it runs from 0 to 2). Measured on macOS 27
    /// with the system's own wallpapers at up to 3000 pixels wide: the same picture resized
    /// to a half, saved again at lower quality, or converted between HEIC and JPEG came out
    /// at 0.01 to 0.19, and resized to a quarter at 0.04 to 0.28. The same design in another
    /// colour came out at 0.20 and up, and unrelated pictures at 0.73 in the middle. 0.25
    /// takes nearly all of the first group and leaves nearly all of the second. Pictures of
    /// only a few hundred pixels vary more, so copies of those may be missed. Nothing found
    /// this way is selected for the user, so a rare near miss costs a look, not a photo.
    static let maximumDistance: Float = 0.25

    /// How many images one scan compares. A feature print takes from a few hundredths to a
    /// quarter of a second, four at a time, so this keeps the search to a minute or two at
    /// most. Above the cap the largest files are taken, because that is where the space is.
    static let maximumPhotos = 1_500

    /// Images smaller than this are icons and thumbnails, not photos.
    static let minimumBytes: Int64 = 100_000

    /// Images larger than this are not read into memory for a comparison.
    static let maximumBytes: Int64 = 150_000_000

    /// Whether macOS compares pictures on this Mac. On some virtual Macs Vision never answers,
    /// and a scan must not wait for it forever: a small picture is tried once, with a limit.
    /// Where it does not work, similar photos are not looked for; identical files still are.
    static let works: Bool = {
        guard let sample = samplePicture() else { return false }
        let done = DispatchSemaphore(value: 0)
        let answered = Mutex(false)
        let thread = Thread {
            let ok = featurePrint(of: sample) != nil
            answered.withLock { $0 = ok }
            done.signal()
        }
        thread.name = "similar photos probe"
        thread.start()
        guard done.wait(timeout: .now() + patience) == .success else {
            gaveUp.withLock { $0 = true }
            return false
        }
        return answered.withLock { $0 }
    }()

    /// A small picture with something in it, as PNG.
    private static func samplePicture() -> Data? {
        let side = 96
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(red: 1, green: 0.8, blue: 0.1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 20, y: 28, width: 50, height: 40))
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let out = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(out, image, nil)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }

    /// The feature print of an image file, or nil if it cannot be read as an image. The
    /// file's bytes are read here, under the placeholder guard, and handed to Vision, so
    /// Vision itself never opens the file.
    static func featurePrint(path: String, size: Int64) -> [Float]? {
        guard !gaveUp.withLock({ $0 }) else { return nil }
        // Decoding leaves large temporary buffers behind: let go of them after every image.
        return autoreleasepool {
            guard let data = FileFacts.contents(path, limit: maximumBytes), Int64(data.count) == size else { return nil }
            return limited(data)
        }
    }

    /// Vision did not answer for one picture in time. It is not asked again in this run of
    /// Sauber: on the virtual Macs where that happens it never answers, and each further
    /// question would wait as long.
    static let gaveUp = Mutex(false)
    /// How long one picture may take. A real one takes a quarter of a second at most.
    static let patience: TimeInterval = 20

    /// A feature print, or nil if Vision does not answer in time. Vision's call cannot be
    /// stopped, so it runs on a thread of its own that is left behind when it hangs.
    private static func limited(_ data: Data) -> [Float]? {
        let done = DispatchSemaphore(value: 0)
        let result = Mutex<[Float]?>(nil)
        let thread = Thread {
            let print = autoreleasepool { featurePrint(of: data) }
            result.withLock { $0 = print }
            done.signal()
        }
        thread.name = "similar photos"
        thread.start()
        guard done.wait(timeout: .now() + patience) == .success else {
            gaveUp.withLock { $0 = true }
            return nil
        }
        return result.withLock { $0 }
    }

    private static func featurePrint(of data: Data) -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        let handler = VNImageRequestHandler(data: data, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first, observation.elementType == .float else { return nil }
        let count = observation.elementCount
        return observation.data.withUnsafeBytes { raw in
            let floats = raw.bindMemory(to: Float.self)
            guard floats.count >= count else { return nil }
            return Array(floats.prefix(count))
        }
    }

    /// The straight-line distance between two feature prints.
    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        return vDSP.distanceSquared(a, b).squareRoot()
    }

    /// Groups prints that lie within `maximumDistance` of each other. Each group is built
    /// around one picture, and every other member is close to that one, so a chain of
    /// pictures that each differ a little never grows into a group of pictures that differ
    /// a lot. Returns groups of two or more, as indexes into `prints`, in the given order.
    static func groups(_ prints: [[Float]?]) -> [[Int]] {
        let limit = maximumDistance * maximumDistance
        var taken = [Bool](repeating: false, count: prints.count)
        var out: [[Int]] = []
        for i in prints.indices {
            guard !taken[i], let seed = prints[i] else { continue }
            if i % 64 == 0, Task.isCancelled { return out }
            var group = [i]
            for j in prints.indices where j > i && !taken[j] {
                guard let other = prints[j], other.count == seed.count else { continue }
                if vDSP.distanceSquared(seed, other) <= limit { group.append(j) }
            }
            guard group.count > 1 else { continue }
            for member in group { taken[member] = true }
            out.append(group)
        }
        return out
    }
}
