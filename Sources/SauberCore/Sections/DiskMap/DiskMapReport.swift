import Foundation

/// What a scan of the home folder found: the tree the Disk Map draws, and its sums.
public struct DiskMapReport: SectionReport, Equatable {
    public static let section = SectionID.diskMap
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?
    /// The home folder, with the folders in it down to the depth the scan lists.
    public var root: DiskMapNode
    /// The disk the home folder is on, as it was when the scan ran.
    public var volume: VolumeInfo

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
        self.root = DiskMapNode(id: "", name: "", path: "")
        self.volume = VolumeInfo(name: "Macintosh HD", totalBytes: 0, freeBytes: 0)
    }

    /// The report for a measured home folder: found is its size, safe and review are the
    /// sums of everything below it.
    public init(root: DiskMapNode, volume: VolumeInfo, units: ByteUnits = .decimal) {
        self.root = root
        self.volume = volume
        self.totals = SectionTotals(
            foundBytes: root.bytes, safeBytes: root.safeBytes, reviewBytes: root.reviewBytes,
            items: root.sortedChildren.count)
        self.headline = "\(ByteFormat.string(root.bytes, units: units)) in your home folder"
        let unread = root.unreadableInside + (root.unreadable ? 1 : 0)
        self.attention = unread > 0
            ? Attention(unread == 1 ? "1 folder not read" : "\(ByteFormat.count(unread)) folders not read", tone: .amber)
            : nil
    }

    /// How much of what is on the disk the home folder accounts for, 0 to 1.
    public var shareOfVolume: Double {
        volume.usedBytes > 0 ? min(Double(root.bytes) / Double(volume.usedBytes), 1) : 0
    }

    /// The sample data: an ordinary Mac's home folder, or a developer's.
    public static func demo(developer: Bool = false) -> DiskMapReport {
        DiskMapReport(
            root: developer ? DiskMapDemo.developerTree() : DiskMapDemo.tree(), volume: developer ? .developerDemo : .demo)
    }

    /// The block the picture shows selected, as the ids that lead to it from the home folder
    /// of `demo()`: Library, then Caches or Developer.
    public static func demoSelection(developer: Bool = false) -> [String] { DiskMapDemo.selection(developer: developer) }
}

/// A disk the map can show.
public struct DiskMapVolume: Sendable, Codable, Equatable, Hashable, Identifiable {
    public var name: String
    /// Where it is mounted: "/" for the startup disk.
    public var root: String
    public var isStartup: Bool

    public var id: String { root }

    public init(name: String, root: String, isStartup: Bool) {
        self.name = name
        self.root = root
        self.isStartup = isStartup
    }

    /// The disk the home folder is on.
    public static func startup(_ env: SystemEnvironment) -> DiskMapVolume {
        DiskMapVolume(
            name: env.isDemo ? VolumeInfo.demo.name : VolumeInfo.name(of: env.home), root: env.root.path, isStartup: true)
    }

    /// The same as `mounted`, off the main actor: a network disk that does not answer can
    /// take its time.
    public static func listMounted(_ env: SystemEnvironment) async -> [DiskMapVolume] {
        mounted(env)
    }

    /// The disks Finder shows, the startup disk first. In the demo and in tests there is
    /// only the one the home folder is on.
    public static func mounted(_ env: SystemEnvironment) -> [DiskMapVolume] {
        let startup = startup(env)
        guard !env.isDemo, env.isRealRoot else { return [startup] }
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsBrowsableKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var others: [DiskMapVolume] = []
        for url in urls {
            let path = url.standardizedFileURL.path
            guard path != "/" else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.volumeIsBrowsable ?? true else { continue }
            others.append(DiskMapVolume(name: values?.volumeName ?? url.lastPathComponent, root: path, isStartup: false))
        }
        return [startup] + others.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// How far a scan has got.
public struct DiskMapProgress: Sendable, Equatable {
    /// The folder being measured, as Sauber shows paths: "~/Library".
    public var path: String
    /// What the folders that are finished add up to.
    public var measuredBytes: Int64
    /// Top-level folders finished, and how many there are.
    public var finished: Int
    public var total: Int

    public init(path: String, measuredBytes: Int64 = 0, finished: Int = 0, total: Int = 0) {
        self.path = path
        self.measuredBytes = measuredBytes
        self.finished = finished
        self.total = total
    }
}
