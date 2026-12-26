import Foundation

/// What is in the user's Trash: how much, how many things, and since when.
public struct TrashStatus: Sendable, Equatable {
    /// Space the Trash takes on disk.
    public var bytes: Int64
    /// Things lying in the Trash as Finder lists them. A folder counts once.
    public var items: Int
    /// When the thing that has been there longest was thrown away.
    public var oldest: Date?
    /// The names of those things, so that emptying the Trash removes them and nothing else.
    public var names: Set<String>

    public init(bytes: Int64, items: Int, oldest: Date?, names: Set<String> = []) {
        self.bytes = bytes
        self.items = items
        self.oldest = oldest
        self.names = names
    }

    public var isEmpty: Bool { items == 0 }

    /// Whether another look found what this one found: as many things, taking as much
    /// space. A question that named one of them is still the right question for the other.
    public func holdsTheSame(as other: TrashStatus) -> Bool {
        items == other.items && bytes == other.bytes
    }

    /// The Trash of the home folder. Trashes on other disks are not Sauber's to empty.
    public static func location(_ env: SystemEnvironment) -> URL {
        env.expand("~/.Trash")
    }

    /// Looks into the Trash. Nil when macOS will not let Sauber list it (it is one of the
    /// folders that need Full Disk Access): then nothing is said about it. Reads only.
    public static func read(_ env: SystemEnvironment) async -> TrashStatus? {
        if env.isDemo { return demo(now: env.now()) }
        let trash = location(env)
        guard FSScan.isFolder(trash), FSScan.isReadable(trash) else { return nil }
        // Finder keeps its own notes in the folder. They are not something the user threw away.
        let children = FSScan.children(trash).filter { $0.lastPathComponent != ".DS_Store" }
        var total = FSMeasure()
        var oldest: Date?
        for child in children {
            if Task.isCancelled { return nil }
            total.add(FSScan.measure(child))
            if let date = dateThrownAway(child) {
                oldest = min(oldest ?? date, date)
            }
        }
        // Called off while the last thing was being measured: the figure is not whole.
        if Task.isCancelled { return nil }
        return TrashStatus(bytes: total.bytes, items: children.count, oldest: oldest,
                           names: Set(children.map(\.lastPathComponent)))
    }

    /// When something was moved into the Trash: the day it was added to the folder. Falls
    /// back to the day it was last changed.
    private static func dateThrownAway(_ url: URL) -> Date? {
        let values = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .contentModificationDateKey])
        return values?.addedToDirectoryDate ?? values?.contentModificationDate
    }

    /// The request that empties the Trash: everything in it is deleted, the folder stays.
    /// It goes through the clean engine like every other removal.
    ///
    /// Nil when `~/.Trash` is not a real folder. A Trash that is missing has nothing to
    /// empty, and one that is a link would have its contents deleted wherever the link
    /// leads, so Sauber leaves it alone.
    ///
    /// - Parameter seen: What the user agreed to. Things thrown away after that stay.
    public static func emptyRequest(_ env: SystemEnvironment, seen: TrashStatus? = nil) -> CleanRequest? {
        let trash = location(env)
        // `isFolder` does not follow a link: a link to a folder is not a folder.
        guard FSScan.isFolder(trash) else { return nil }
        return CleanRequest(id: "trash", section: .systemJunk, title: "Trash", paths: [trash], method: .deleteContents,
                            onlyChildren: seen.map { $0.names.union([".DS_Store"]) })
    }

    /// The Trash in the sample data: 0.5 GB in 37 items, the oldest from October.
    public static func demo(now: Date = Date()) -> TrashStatus {
        TrashStatus(bytes: 500_000_000, items: 37, oldest: lastOctober(before: now))
    }

    /// The middle of the latest October that is over.
    private static func lastOctober(before now: Date) -> Date {
        let cal = Calendar(identifier: .gregorian)
        let month = cal.component(.month, from: now), year = cal.component(.year, from: now)
        let parts = DateComponents(year: month > 10 ? year : year - 1, month: 10, day: 15, hour: 12)
        return cal.date(from: parts) ?? now.addingTimeInterval(-70 * 86_400)
    }

    // MARK: - Words

    /// The size as the popover writes it: in gigabytes like the figures around it once it
    /// is a tenth of one ("0.5 GB"), and as Finder would below that ("64 MB").
    public func size(units: ByteUnits = .decimal) -> String {
        let tenth = Int64(MenuBarTiles.gigabyte(units) / 10)
        guard bytes >= tenth else { return ByteFormat.string(bytes, units: units) }
        return ByteFormat.gigabytes(bytes, units: units) + " GB"
    }

    /// "Trash holds 0.5 GB"
    public func title(units: ByteUnits = .decimal) -> String {
        "Trash holds \(size(units: units))"
    }

    /// "37 items, oldest from October"
    public func detail(now: Date = Date()) -> String {
        let count = "\(ByteFormat.count(items)) \(items == 1 ? "item" : "items")"
        guard let since = Self.since(oldest, now: now) else { return count }
        return items == 1 ? "\(count), from \(since)" : "\(count), oldest from \(since)"
    }

    /// A day as a rough "since when": "today", "this month", "October", "October 2024".
    static func since(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        // Month names are the Gregorian ones whatever calendar the Mac is set to. The
        // user's time zone still decides where a day ends.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        if cal.isDate(date, inSameDayAs: now) { return "today" }
        let months = cal.dateComponents([.month], from: startOfMonth(date, cal), to: startOfMonth(now, cal)).month ?? 0
        if months <= 0 { return "this month" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.calendar = cal
        // A month name alone is clear for the last eleven months. After that it needs its year.
        f.dateFormat = months < 12 ? "MMMM" : "MMMM yyyy"
        return f.string(from: date)
    }

    private static func startOfMonth(_ date: Date, _ cal: Calendar) -> Date {
        cal.date(from: cal.dateComponents([.year, .month], from: date)) ?? date
    }
}
