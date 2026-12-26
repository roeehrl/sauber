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

    /// The volume a folder is on. Falls back to zeros if macOS will not say, and to the space
    /// that is free right now if it does not say in time what it could clear.
    public static func of(_ url: URL) -> VolumeInfo {
        of(url, clearable: .shared)
    }

    static func of(_ url: URL, clearable: ClearableSpace, limit: TimeInterval = ClearableSpace.limit) -> VolumeInfo {
        // A new URL each time: a URL remembers what it was told about its volume.
        let url = URL(fileURLWithPath: url.path)
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey]
        guard let v = try? url.resourceValues(forKeys: keys) else {
            return VolumeInfo(name: unnamed, totalBytes: 0, freeBytes: 0)
        }
        let free = clearable.bytes(on: url, limit: limit) ?? 0
        return VolumeInfo(
            name: v.volumeName ?? unnamed,
            totalBytes: Int64(v.volumeTotalCapacity ?? 0),
            freeBytes: free > 0 ? free : Int64(v.volumeAvailableCapacity ?? 0))
    }

    /// Only the name, which macOS always knows at once.
    public static func name(of url: URL) -> String {
        (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? unnamed
    }

    private static let unnamed = "Macintosh HD"

    public static func startup(_ env: SystemEnvironment) -> VolumeInfo {
        env.isDemo ? .demo(env) : of(env.home)
    }

    /// The disk of the sample data: a full one, as most people meet Sauber with.
    public static let demo = VolumeInfo(name: "Macintosh HD", totalBytes: 494_400_000_000, freeBytes: 41_200_000_000)
    /// The disk of the sample Mac with development tools.
    public static let developerDemo = VolumeInfo(name: "Macintosh HD", totalBytes: 994_700_000_000, freeBytes: 194_800_000_000)

    static func demo(_ env: SystemEnvironment) -> VolumeInfo { env.isDeveloperDemo ? developerDemo : demo }
}
