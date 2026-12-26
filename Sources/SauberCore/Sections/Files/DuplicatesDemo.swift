import Foundation

// The sample data for Duplicates, for the demo and the pictures.

public extension DuplicatesReport {
    /// 87 sets of identical files holding 212 files, of which 125
    /// copies can go and free 3.1 GB, and 12 sets of similar photos.
    ///
    /// The screen lists nine sets and sums the rest up as "78 more sets, 1.7 GB": 183 files,
    /// 105 spare copies.
    static func demo() -> DuplicatesReport {
        .found(exact: DuplicatesDemo.named + DuplicatesDemo.more, similar: DuplicatesDemo.similar, keep: .oldest)
    }
}

enum DuplicatesDemo {
    static let home = "/Users/you"

    static func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 10) -> Date {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour) = (year, month, day, hour)
        return Calendar.current.date(from: parts) ?? Date(timeIntervalSince1970: 0)
    }

    /// A set whose copies sit in `folders`, the first made at `first` and each next one
    /// `hoursApart` later.
    static func set(
        _ name: String, bytes: Int64, folders: [String], first: Date, hoursApart: Double = 2,
        match: DuplicateSet.Match = .exact, detail: String? = nil, shrinkBy: Int64 = 0
    ) -> DuplicateSet {
        let copies = folders.enumerated().map { index, folder in
            let created = first.addingTimeInterval(Double(index) * hoursApart * 3600)
            let size = bytes - Int64(index) * shrinkBy
            return DuplicateCopy(
                path: "\(home)\(folder.dropFirst())/\(name)", displayPath: "\(folder)/\(name)", created: created,
                modified: created, logicalBytes: size, bytes: size)
        }
        return DuplicateSet(
            id: "sample:\(match.rawValue):\(name)", match: match, name: name, kind: .of(name), copies: copies,
            detail: detail)
    }

    /// The nine sets the screen lists.
    static let named: [DuplicateSet] = [
        set("beach-holiday.mov", bytes: 412_000_000, folders: ["~/Movies/Holidays", "~/Downloads"],
            first: day(2025, 3, 4), detail: L("1 min 52 s")),
        set("choir-concert.mp4", bytes: 388_000_000, folders: ["~/Movies/Choir", "~/Downloads"],
            first: day(2025, 5, 19), hoursApart: 26),
        set("Pixelbarn 3.2.pkg", bytes: 82_000_000, folders: ["~/Downloads", "~/Desktop", "~/Documents/Installers"],
            first: day(2025, 6, 2), hoursApart: 30),
        set("garden-photos-march.zip", bytes: 151_000_000, folders: ["~/Documents/Garden", "~/Desktop"],
            first: day(2025, 3, 28), hoursApart: 5),
        set("birthday-slideshow.key", bytes: 44_000_000,
            folders: ["~/Documents/Family", "~/Desktop", "~/Downloads", "~/Documents/Archive"],
            first: day(2024, 11, 12), hoursApart: 200),
        set("recipe-collection.pdf", bytes: 18_000_000,
            folders: ["~/Documents/Recipes", "~/Desktop", "~/Downloads", "~/Documents/Archive", "~/Documents/Shared"],
            first: day(2025, 7, 1), hoursApart: 49),
        set("travel-plans.key", bytes: 38_000_000, folders: ["~/Documents/Travel", "~/Desktop"],
            first: day(2025, 2, 17), hoursApart: 73),
        set("IMG_4821.HEIC", bytes: 6_100_000, folders: ["~/Pictures/Imports", "~/Desktop", "~/Downloads"],
            first: day(2025, 8, 9), hoursApart: 1),
        set("invitation-template.docx", bytes: 1_200_000,
            folders: ["~/Documents/Letters", "~/Desktop", "~/Downloads", "~/Documents/Archive", "~/Documents/Shared",
                      "~/Documents/Templates"],
            first: day(2024, 9, 3), hoursApart: 500),
    ]

    /// The 78 sets the screen sums up in one row. 27 have three copies and 51 have two,
    /// which makes 183 files and 105 spare copies; the sizes are chosen so the spare copies
    /// come to exactly 1.7 GB.
    static let more: [DuplicateSet] = {
        let stems = [
            "family-tree", "summer-party", "budget-2025", "invitation", "lease-signed", "podcast-episode-12",
            "phone-backup", "knitting-pattern", "scan-0412", "song-list", "book-notes", "bird-sounds", "floor-plan",
        ]
        let extensions = ["pdf", "zip", "mov", "png", "pptx", "csv"]
        let places = ["~/Documents/Home", "~/Downloads", "~/Desktop"]
        return (0..<78).map { i in
            let name = "\(stems[i % stems.count]).\(extensions[i / stems.count])"
            let copies = i % 26 < 9 ? 3 : 2
            let bytes = Int64(33 + (i * 7) % 286) * 100_000
            return set(name, bytes: bytes, folders: Array(places.prefix(copies)),
                       first: day(2025, 1 + i % 12, 1 + i % 27), hoursApart: Double(3 + i % 40))
        }
    }()

    /// Twelve sets of photos that look alike. The copies of a set differ a little in size,
    /// as a resized or re-saved photo does.
    static let similar: [DuplicateSet] = {
        let places = ["~/Pictures/Imports", "~/Desktop", "~/Downloads", "~/Documents/Scans"]
        return (0..<12).map { i in
            let name = "IMG_\(5103 + i * 17).HEIC"
            let bytes = Int64(24 + (i * 5) % 37) * 100_000
            return set(name, bytes: bytes, folders: Array(places.prefix(2 + i % 3)),
                       first: day(2025, 1 + i, 3 + i), hoursApart: Double(1 + i * 6), match: .similar,
                       shrinkBy: 300_000)
        }
    }()
}
