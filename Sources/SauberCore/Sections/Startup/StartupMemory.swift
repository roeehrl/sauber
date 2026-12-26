import Foundation

/// Remembers which startup items earlier scans saw, so a scan can say which are new.
///
/// "New since the last scan" compares with the last scan of an earlier sitting: scans that
/// follow each other within twelve hours count as one look at the Mac. Otherwise scanning
/// twice in a row (which the app does after every clean) would wipe the "New" marks before
/// anyone had read them.
public struct StartupMemory: Codable, Sendable, Equatable {
    /// When each item was first seen, by its id.
    public var firstSeen: [String: Date]
    /// When the last scan ran.
    public var lastScan: Date
    /// Items first seen after this moment are new.
    public var baseline: Date
    /// The kinds of item that at least one scan could read in full. The first time a kind
    /// can be read (the helper tool was installed, say), everything of that kind appears at
    /// once, and none of it is news.
    public var kindsRead: [String]

    public static let fileName = "startup-items.json"
    /// Scans closer together than this belong to the same sitting.
    public static let sitting: TimeInterval = 12 * 3600

    public static func file(in paths: AppPaths) -> URL {
        paths.state.appendingPathComponent(fileName)
    }

    /// Notes the items of this scan and returns the ids that are new. Nothing is new on the
    /// very first scan: there is nothing to compare with.
    ///
    /// `unread` names the kinds this scan could not read in full. Nothing is forgotten by
    /// such a scan, or what it could not see would come back as "new" the next time.
    ///
    /// `seen` is false for a scan that nobody watches. It says what is new and leaves the
    /// memory as it is, so the next scan that the user looks at marks the same items. Only
    /// when there is no memory yet does it start one: that marks nothing either way.
    public static func note(
        _ items: [(id: String, kind: StartupKind)], unread: Set<StartupKind> = [], seen: Bool = true, now: Date, file: URL
    ) -> Set<String> {
        let readNow = StartupKind.allCases.filter { !unread.contains($0) }.map(\.rawValue)
        guard var memory = load(file) else {
            let first = StartupMemory(
                firstSeen: Dictionary(items.map { ($0.id, now) }, uniquingKeysWith: { a, _ in a }),
                lastScan: now, baseline: now, kindsRead: readNow)
            first.save(file)
            return []
        }
        if now.timeIntervalSince(memory.lastScan) > sitting {
            memory.baseline = memory.lastScan
        }
        for item in items where memory.firstSeen[item.id] == nil {
            // A kind that is being read for the first time has no "before" to compare with.
            memory.firstSeen[item.id] = memory.kindsRead.contains(item.kind.rawValue) ? now : memory.baseline
        }
        // Something that went away and comes back later is new again, so what is gone is
        // forgotten, but only by a scan that could see everything.
        if unread.isEmpty {
            let present = Set(items.map(\.id))
            memory.firstSeen = memory.firstSeen.filter { present.contains($0.key) }
        }
        memory.kindsRead = Array(Set(memory.kindsRead).union(readNow)).sorted()
        memory.lastScan = now
        if seen { memory.save(file) }
        return Set(items.map(\.id).filter { id in memory.firstSeen[id].map { $0 > memory.baseline } ?? false })
    }

    /// Nil when there is no file yet, or it cannot be understood: both count as a first scan.
    public static func load(_ file: URL) -> StartupMemory? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(StartupMemory.self, from: data)
    }

    func save(_ file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) { try? data.write(to: file, options: .atomic) }
    }
}
