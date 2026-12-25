import Accelerate
import Darwin
import Foundation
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

    /// The feature print of an image file, or nil if it cannot be read as an image. The
    /// file's bytes are read here, under the placeholder guard, and handed to Vision, so
    /// Vision itself never opens the file.
    static func featurePrint(path: String, size: Int64) -> [Float]? {
        // Decoding leaves large temporary buffers behind: let go of them after every image.
        autoreleasepool {
            guard size <= maximumBytes, let data = contents(path: path, size: size) else { return nil }
            return featurePrint(of: data)
        }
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

    /// The file's contents, read without ever downloading an iCloud placeholder.
    private static func contents(path: String, size: Int64) -> Data? {
        QuietRead.reading {
            let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, Int64(st.st_size) == size,
                  !QuietRead.isDataless(st)
            else { return nil }
            var data = Data(count: Int(size))
            let ok = data.withUnsafeMutableBytes { raw -> Bool in
                guard let base = raw.baseAddress else { return size == 0 }
                var done = 0
                while done < raw.count {
                    let n = read(fd, base + done, raw.count - done)
                    if n < 0 {
                        if errno == EINTR { continue }
                        return false
                    }
                    if n == 0 { return false }
                    done += n
                }
                return true
            }
            return ok ? data : nil
        }
    }
}
