import CryptoKit
import Darwin
import Foundation

/// Fingerprints of a file's contents, for telling identical files apart from files that
/// only happen to be the same size.
///
/// Every read goes through `DatalessGuard`, and the file is checked again once it is open:
/// if it is no longer a plain file of the size the walk saw, or its contents have moved to
/// iCloud, there is no fingerprint and the file drops out of the comparison.
enum FileHasher {
    /// How much is read from each end for the quick fingerprint.
    static let edgeBytes = 64 * 1024
    /// How much is read at a time for the full one.
    static let chunkBytes = 1024 * 1024

    /// SHA-256 over the first and the last 64 KB. A file of up to 128 KB is read whole, so
    /// for those this is already the fingerprint of everything in it.
    static func edgeDigest(path: String, size: Int64) -> Data? {
        DatalessGuard.reading {
            guard let fd = open(path: path, expectedSize: size) else { return nil }
            defer { close(fd) }
            var hasher = SHA256()
            let edge = Int64(edgeBytes)
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: edgeBytes * 2, alignment: 16)
            defer { buffer.deallocate() }

            if size <= edge * 2 {
                guard readFully(fd, into: buffer, count: Int(size), at: 0) else { return nil }
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: Int(size)))
            } else {
                guard readFully(fd, into: buffer, count: edgeBytes, at: 0),
                      readFully(fd, into: buffer + edgeBytes, count: edgeBytes, at: size - edge)
                else { return nil }
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: edgeBytes * 2))
            }
            return Data(hasher.finalize())
        }
    }

    /// Whether `edgeDigest` already covered every byte of a file this size.
    static func edgeCoversWholeFile(size: Int64) -> Bool {
        size <= Int64(edgeBytes) * 2
    }

    /// SHA-256 over the whole file, read a megabyte at a time so a large file never sits in
    /// memory. Stops and returns nil when the task is cancelled.
    static func fullDigest(path: String, size: Int64) -> Data? {
        DatalessGuard.reading {
            guard let fd = open(path: path, expectedSize: size) else { return nil }
            defer { close(fd) }
            // These reads are one pass over a lot of data: keep them out of the file cache.
            _ = fcntl(fd, F_NOCACHE, 1)
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunkBytes, alignment: 16_384)
            defer { buffer.deallocate() }

            var hasher = SHA256()
            var total: Int64 = 0
            while true {
                if Task.isCancelled { return nil }
                let n = read(fd, buffer, chunkBytes)
                if n < 0 {
                    if errno == EINTR { continue }
                    return nil
                }
                if n == 0 { break }
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: n))
                total += Int64(n)
            }
            // A file that grew or shrank while it was read is not the file the walk saw.
            guard total == size else { return nil }
            return Data(hasher.finalize())
        }
    }

    // MARK: - Reading

    /// Opens a file for reading without following a link, and only if it is still a plain
    /// file of the expected size whose contents are on this Mac.
    private static func open(path: String, expectedSize: Int64) -> Int32? {
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, Int64(st.st_size) == expectedSize,
              !DatalessGuard.isDataless(st)
        else {
            close(fd)
            return nil
        }
        return fd
    }

    private static func readFully(_ fd: Int32, into buffer: UnsafeMutableRawPointer, count: Int, at offset: Int64) -> Bool {
        var done = 0
        while done < count {
            let n = pread(fd, buffer + done, count - done, off_t(offset) + off_t(done))
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            if n == 0 { return false }
            done += n
        }
        return true
    }
}

/// Runs work over a list a few items at a time and gives the results back in order.
enum Bounded {
    /// `each` runs off the caller's thread, at most `limit` at once. `finished` is called on
    /// the caller's side as each item completes, with how many are done. A `nil` in the
    /// result marks an item that was not started because the task was cancelled.
    static func map<Item: Sendable, Result: Sendable>(
        _ items: [Item], limit: Int,
        each: @escaping @Sendable (Item) -> Result,
        finished: (_ done: Int, _ item: Item) -> Void = { _, _ in }
    ) async -> [Result?] {
        var results = [Result?](repeating: nil, count: items.count)
        guard !items.isEmpty else { return results }
        await withTaskGroup(of: (Int, Result).self) { group in
            var next = 0
            var done = 0
            while next < min(max(limit, 1), items.count) {
                let index = next
                let item = items[index]
                group.addTask { (index, each(item)) }
                next += 1
            }
            for await (index, result) in group {
                results[index] = result
                done += 1
                finished(done, items[index])
                if next < items.count, !Task.isCancelled {
                    let following = next
                    let item = items[following]
                    group.addTask { (following, each(item)) }
                    next += 1
                }
            }
        }
        return results
    }
}
