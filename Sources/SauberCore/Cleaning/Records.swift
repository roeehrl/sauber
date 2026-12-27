import Darwin
import Foundation

// MARK: - The activity log

/// One line of something Sauber did, with its size.
public struct ActivityDetail: Sendable, Codable, Equatable {
    public var path: String
    public var bytes: Int64

    public init(path: String, bytes: Int64) {
        self.path = path
        self.bytes = bytes
    }
}

/// Something Sauber did: a scan, a clean, a maintenance task, an update.
public struct ActivityEntry: Sendable, Codable, Identifiable, Equatable {
    public enum Kind: String, Codable, Sendable { case scan, clean, uninstall, maintenance, update, startup, protection }

    public var id: UUID
    public var date: Date
    public var kind: Kind
    /// "Clean", "Verify startup disk".
    public var title: String
    /// "41.6 GB cleared, 388 items", "No errors".
    public var result: String
    public var bytes: Int64?
    public var items: Int?
    /// Every path removed, with its size.
    public var details: [ActivityDetail]
    /// The agent that asked for it, or nil when the user did.
    public var by: String?
    /// What it was, in a word that is the same in every language, where code has to find
    /// the entry again: the id of a maintenance task. The title is for people and changes
    /// with the language.
    public var task: String?
    /// Whether it worked, where that is known. The result says so in words.
    public var ok: Bool?

    /// Set around the work an agent asked for, so that whatever it writes to the log says so.
    @TaskLocal public static var agent: String?

    public init(
        id: UUID = UUID(), date: Date = Date(), kind: Kind, title: String, result: String,
        bytes: Int64? = nil, items: Int? = nil, details: [ActivityDetail] = [], by: String? = ActivityEntry.agent,
        task: String? = nil, ok: Bool? = nil
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.title = title
        self.result = result
        self.bytes = bytes
        self.items = items
        self.details = details
        self.by = by
        self.task = task
        self.ok = ok
    }
}

/// The record of what Sauber did, one file per entry, pruned after a number of days.
public actor ActivityLog {
    private let directory: URL
    private var memory: [ActivityEntry] = []
    private let persists: Bool

    /// `directory` nil keeps the log in memory only (tests, the demo).
    public init(directory: URL?) {
        self.directory = directory ?? URL(fileURLWithPath: "/dev/null")
        self.persists = directory != nil
    }

    public func record(_ entry: ActivityEntry) {
        memory.append(entry)
        guard persists else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = Self.stamp.string(from: entry.date) + "-" + entry.kind.rawValue + "-" + entry.id.uuidString.prefix(8) + ".json"
        if let data = try? Self.encoder.encode(entry) {
            try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
        }
    }

    /// Newest first.
    public func entries(limit: Int = 200) -> [ActivityEntry] {
        guard persists else { return Array(memory.sorted { $0.date > $1.date }.prefix(limit)) }
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        var out: [ActivityEntry] = []
        for file in files.prefix(limit) {
            if let data = try? Data(contentsOf: file), let e = try? Self.decoder.decode(ActivityEntry.self, from: data) {
                out.append(e)
            }
        }
        return out.sorted { $0.date > $1.date }
    }

    /// Removes entries older than `days`.
    public func prune(olderThanDays days: Int, now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        memory.removeAll { $0.date < cutoff }
        guard persists else { return }
        for e in entries(limit: 10_000) where e.date < cutoff {
            let prefix = Self.stamp.string(from: e.date) + "-" + e.kind.rawValue + "-" + e.id.uuidString.prefix(8)
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(prefix + ".json"))
        }
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f
    }()

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

// MARK: - The Trash journal

/// Something Sauber moved to the Trash, and where it came from.
public struct TrashedItem: Sendable, Codable, Identifiable, Equatable {
    public var id: UUID
    public var date: Date
    public var original: String
    public var trashed: String
    public var bytes: Int64
}

/// Remembers where each trashed file came from, so Sauber can put it back. Finder's own
/// "Put Back" is not reliable for files another app trashed.
///
/// The file holds one entry per line, so noting one more thing adds a line and leaves the
/// rest alone, however long the list is.
public actor TrashJournal {
    private let file: URL?
    private var items: [TrashedItem] = []
    /// The file was looked over once, so entries can be added to its end.
    private var tidied = false

    /// `file` nil keeps the journal in memory only.
    public init(file: URL?) {
        self.file = file
    }

    public func record(original: URL, trashed: URL, bytes: Int64) {
        if !tidied { tidy() }
        let item = TrashedItem(id: UUID(), date: Date(), original: original.path, trashed: trashed.path, bytes: bytes)
        guard let file else {
            items.append(item)
            return
        }
        Self.append(item, to: file)
    }

    /// What can still be put back: entries whose file is still in the Trash. Newest first.
    public func restorable() -> [TrashedItem] {
        tidy()
        // Entries from the same second stay in the order they were noted, newest first.
        return items.enumerated()
            .filter { FSScan.exists(URL(fileURLWithPath: $0.element.trashed)) }
            .sorted { ($0.element.date, $0.offset) > ($1.element.date, $1.offset) }
            .map(\.element)
    }

    public enum PutBackError: Error, Sendable, CustomStringConvertible {
        case gone, occupied(String)
        public var description: String {
            switch self {
            case .gone: L("It is no longer in the Trash")
            case .occupied(let p): L("Something else is at \(p) now")
            }
        }
    }

    /// Moves a trashed item back to where it was.
    public func putBack(_ id: UUID) throws {
        tidy()
        guard let item = items.first(where: { $0.id == id }) else { throw PutBackError.gone }
        let from = URL(fileURLWithPath: item.trashed), to = URL(fileURLWithPath: item.original)
        guard FSScan.exists(from) else { throw PutBackError.gone }
        guard !FSScan.exists(to) else { throw PutBackError.occupied(item.original) }
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: from, to: to)
        items.removeAll { $0.id == id }
        save()
    }

    // MARK: - The file

    /// Reads the journal and forgets what has left the Trash. The file is read again each
    /// time, because the app and the `sauber` command both add to it.
    private func tidy() {
        var needsSaving = false
        if let file, let data = try? Data(contentsOf: file) {
            (items, needsSaving) = Self.read(data)
        }
        tidied = true
        let before = items.count
        items.removeAll { Self.isGone($0.trashed) }
        if needsSaving || items.count != before { save() }
    }

    /// Nothing is at the path. A path that cannot be looked at, for lack of permission, may
    /// well have something, so it does not count as gone.
    private static func isGone(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    /// The entries in a journal file, and whether the file has to be written again before a
    /// line can be added: earlier versions wrote one list, and a line that was cut off must
    /// not run into the next one.
    private static func read(_ data: Data) -> (items: [TrashedItem], needsSaving: Bool) {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        if let list = try? d.decode([TrashedItem].self, from: data) { return (list, true) }
        let newline = UInt8(ascii: "\n")
        let lines = data.split(separator: newline)
        let items = lines.compactMap { try? d.decode(TrashedItem.self, from: $0) }
        return (items, items.count != lines.count || (data.last.map { $0 != newline } ?? false))
    }

    /// An entry as one line, line break included.
    private static func line(_ item: TrashedItem) -> Data? {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        guard var data = try? e.encode(item) else { return nil }
        data.append(UInt8(ascii: "\n"))
        return data
    }

    private static func append(_ item: TrashedItem, to file: URL) {
        guard let data = line(item) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644)
        guard fd >= 0 else { return }
        try? FileHandle(fileDescriptor: fd, closeOnDealloc: true).write(contentsOf: data)
    }

    private func save() {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = items.compactMap(Self.line).reduce(into: Data()) { $0.append($1) }
        try? data.write(to: file, options: .atomic)
    }
}
