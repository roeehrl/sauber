import Foundation

/// The startup disk in three numbers.
public struct VolumeInfo: Sendable, Codable, Equatable {
    public var name: String
    public var totalBytes: Int64
    /// Free space as Finder reports it, which counts what macOS can clear on demand.
    public var freeBytes: Int64

    public init(name: String, totalBytes: Int64, freeBytes: Int64) {
        self.name = name
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
    }

    public var usedBytes: Int64 { max(totalBytes - freeBytes, 0) }

    /// The volume a folder is on. Falls back to zeros if macOS will not say.
    public static func of(_ url: URL) -> VolumeInfo {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
        ]
        guard let v = try? url.resourceValues(forKeys: keys) else {
            return VolumeInfo(name: "Macintosh HD", totalBytes: 0, freeBytes: 0)
        }
        let free = v.volumeAvailableCapacityForImportantUsage ?? Int64(v.volumeAvailableCapacity ?? 0)
        return VolumeInfo(
            name: v.volumeName ?? "Macintosh HD",
            totalBytes: Int64(v.volumeTotalCapacity ?? 0),
            freeBytes: free > 0 ? free : Int64(v.volumeAvailableCapacity ?? 0))
    }

    public static func startup(_ env: SystemEnvironment) -> VolumeInfo {
        env.isDemo ? .demo : of(env.home)
    }

    /// The disk in the mockups.
    public static let demo = VolumeInfo(name: "Macintosh HD", totalBytes: 994_700_000_000, freeBytes: 194_800_000_000)
}
