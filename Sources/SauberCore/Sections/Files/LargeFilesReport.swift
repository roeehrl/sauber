import Foundation

/// One big file that has not been opened for a long time.
public struct LargeFile: Sendable, Codable, Identifiable, Hashable {
    /// The full path. It is also the row's identity.
    public var path: String
    public var name: String
    /// The folder it is in, as Sauber shows it: "~/Downloads".
    public var folder: String
    public var kind: FileKind
    /// Space on disk.
    public var bytes: Int64
    public var created: Date
    public var modified: Date
    /// Spotlight's last-used date or the access time, whichever is later.
    public var lastOpened: Date
    /// The site it was downloaded from, when a browser noted it: "releases.ubuntu.com".
    public var downloadedFrom: String?

    public var id: String { path }
    public var url: URL { URL(fileURLWithPath: path) }

    public init(
        path: String, name: String, folder: String, kind: FileKind, bytes: Int64, created: Date, modified: Date,
        lastOpened: Date, downloadedFrom: String? = nil
    ) {
        self.path = path
        self.name = name
        self.folder = folder
        self.kind = kind
        self.bytes = bytes
        self.created = created
        self.modified = modified
        self.lastOpened = lastOpened
        self.downloadedFrom = downloadedFrom
    }

    /// Whether the file on disk is still the one the scan saw.
    public func isUnchangedOnDisk() -> Bool {
        FileIdentity.isUnchanged(path: path, modified: modified)
    }

    /// The Kind column: "Disk image", or "XYZ file" for a type Sauber has no name for.
    public var kindTitle: String { FileKind.title(for: name) }

    /// "Sauber's read": one or two plain sentences on what the file probably is and how easy
    /// it is to get back. It is worked out from the kind, the name and where the file came
    /// from. Sauber never opens the file to write it.
    public var read: String {
        let downloaded = downloadedFrom != nil
        let ext = (name as NSString).pathExtension.lowercased()
        switch kind {
        case .diskImage:
            if FileKind.virtualDiskExtensions.contains(ext) {
                return L("A virtual machine's disk. Everything set up inside that machine lives in it, so remove it only if you are done with the machine.")
            }
            if downloaded {
                return usedOnce
                    ? L("An installer image you used once. It can be downloaded again, so this is one of the easier calls.")
                    : L("A disk image you downloaded. It can be downloaded again, so this is one of the easier calls.")
            }
            return L("A disk image that was made or copied here. Open it to see what is inside before it goes.")
        case .video:
            if name.hasPrefix("Screen Recording") {
                return L("A screen recording. If it was already shared or cut into something else, the original is spare.")
            }
            return downloaded
                ? L("A video you downloaded. If you can get it again, it does not need to stay here.")
                : L("A video. It may be the only copy, so look at it before it goes.")
        case .archive:
            if ext == "xip" {
                return L("An Xcode archive from Apple. Once Xcode is installed it is not needed, and Apple offers it again.")
            }
            return downloaded
                ? L("An archive you downloaded. If its contents are already unpacked or installed, the archive is spare.")
                : L("An archive that was made here. It may be the only copy of what is inside, so check before it goes.")
        case .databaseDump:
            return L("A database export. It can be made again only while the database it came from still exists.")
        case .database:
            return L("A database file. An app may still read it, so find out which one before it goes.")
        case .installer:
            return L("An installer. Once the software is installed it is spare, and it can be downloaded again.")
        case .modelWeights:
            return L("Model weights. They can usually be downloaded again from where they came from.")
        case .data:
            return L("A data file. Keep it if it is the source of work you still need.")
        case .log:
            return L("A log. Programs write these as they run, and an old one is rarely read again.")
        case .audio:
            return L("An audio file. It may be the only copy, so listen to it before it goes.")
        case .photo, .designFile, .pdf, .presentation, .document, .spreadsheet:
            return downloaded
                ? L("Something you downloaded and have not opened in a long time. If you can get it again, it does not need to stay here.")
                : L("Your own work, by the look of it. Sauber leaves this call to you.")
        case .other:
            return L("Sauber cannot tell what this file is for. Look at it before it goes.")
        }
    }

    /// Opened within two days of arriving and never again.
    private var usedOnce: Bool {
        lastOpened.timeIntervalSince(created) < 2 * 86_400
    }
}

/// What a scan of Large & Old Files found.
public struct LargeFilesReport: SectionReport {
    public static let section = SectionID.largeFiles
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?
    /// The files, largest first.
    public var files: [LargeFile]
    /// The thresholds the scan used, from Settings.
    public var minimumBytes: Int64
    public var minimumDays: Int
    /// Folders the scan could not read, as they are displayed. Files in them are not listed.
    public var unreadable: [String]

    public init(
        totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil,
        files: [LargeFile] = [], minimumBytes: Int64 = 1_000_000_000, minimumDays: Int = 365,
        unreadable: [String] = []
    ) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
        self.files = files
        self.minimumBytes = minimumBytes
        self.minimumDays = minimumDays
        self.unreadable = unreadable
    }

    /// A report of `files`, with the totals and the headline worked out from them. Nothing
    /// here is selected for the user, so all of it counts as worth a look.
    public static func found(
        _ files: [LargeFile], minimumBytes: Int64, minimumDays: Int, unreadable: [String] = []
    ) -> LargeFilesReport {
        let sorted = files.sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
        let bytes = sorted.reduce(Int64(0)) { $0 + $1.bytes }
        return LargeFilesReport(
            totals: SectionTotals(foundBytes: bytes, safeBytes: 0, reviewBytes: bytes, items: sorted.count),
            headline: headline(items: sorted.count, minimumBytes: minimumBytes, minimumDays: minimumDays),
            files: sorted, minimumBytes: minimumBytes, minimumDays: minimumDays, unreadable: unreadable)
    }

    /// "41 files over 1 GB, unopened for a year or more"
    public static func headline(items: Int, minimumBytes: Int64, minimumDays: Int) -> String {
        let size = FilePhrases.sizeFloor(minimumBytes)
        let age = FilePhrases.age(days: minimumDays)
        guard items > 0 else { return L("No files over \(size) left unopened for \(age)") }
        return L("\(items) files over \(size), unopened for \(age) or more")
    }

    /// Takes files out of the report, after they went to the Trash, and brings the totals
    /// and the headline up to date.
    public mutating func remove(_ ids: Set<String>) {
        let gone = files.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        files.removeAll { ids.contains($0.id) }
        let bytes = gone.reduce(Int64(0)) { $0 + $1.bytes }
        totals.foundBytes = max(totals.foundBytes - bytes, 0)
        totals.reviewBytes = max(totals.reviewBytes - bytes, 0)
        totals.items = max(totals.items - gone.count, 0)
        if files.isEmpty { totals = .zero }
        headline = Self.headline(items: totals.items, minimumBytes: minimumBytes, minimumDays: minimumDays)
    }

    /// The requests that move the chosen files to the Trash, and the names of those left
    /// alone because they are gone or have changed since the scan.
    public func removal(of ids: Set<String>) -> (requests: [CleanRequest], changed: [String]) {
        var requests: [CleanRequest] = []
        var changed: [String] = []
        for file in files where ids.contains(file.id) {
            guard file.isUnchangedOnDisk() else {
                changed.append(file.name)
                continue
            }
            requests.append(CleanRequest(
                id: file.id, section: .largeFiles, title: file.name, paths: [file.url], method: .trash))
        }
        return (requests, changed)
    }

    // MARK: - Sample data

    /// Eleven files of an ordinary Mac, 24.6 GB together.
    public static func demo() -> LargeFilesReport {
        let home = "/Users/you"
        func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
            var parts = DateComponents()
            (parts.year, parts.month, parts.day, parts.hour) = (y, m, d, hour)
            return Calendar.current.date(from: parts) ?? Date(timeIntervalSince1970: 0)
        }
        func file(
            _ name: String, _ folder: String, opened: Date, created: Date, gb: Double, from: String? = nil
        ) -> LargeFile {
            LargeFile(
                path: "\(home)\(folder.dropFirst())/\(name)", name: name, folder: folder, kind: .of(name),
                bytes: Int64((gb * 1_000_000_000).rounded()), created: created, modified: created,
                lastOpened: opened, downloadedFrom: from)
        }
        let files = [
            file("Summer trip 2023.mov", "~/Movies", opened: day(2024, 1, 14, hour: 17), created: day(2023, 8, 27), gb: 5.2),
            file("Old Mac backup.dmg", "~/Documents", opened: day(2024, 3, 3, hour: 15), created: day(2022, 11, 30), gb: 4.1),
            file("Screen Recording 2025-02-11.mov", "~/Movies", opened: day(2025, 2, 11, hour: 17), created: day(2025, 2, 11), gb: 3.3),
            file("Wedding video, full length.mp4", "~/Movies", opened: day(2025, 6, 14), created: day(2024, 9, 12), gb: 2.6),
            file("Pixelbarn 3 Installer.dmg", "~/Downloads", opened: day(2025, 8, 22), created: day(2025, 8, 21), gb: 1.9,
                 from: "downloads.pixelbarn.example"),
            file("Photos from old phone.zip", "~/Documents", opened: day(2025, 1, 30), created: day(2025, 1, 30, hour: 9), gb: 1.8),
            file("Family videos.zip", "~/Downloads", opened: day(2025, 10, 17), created: day(2025, 10, 15), gb: 1.4,
                 from: "share.cloudkeep.example"),
            file("School play.mov", "~/Movies", opened: day(2025, 9, 5), created: day(2025, 6, 20), gb: 1.2),
            file("Orchard Quest Setup.dmg", "~/Downloads", opened: day(2025, 11, 19, hour: 16), created: day(2025, 11, 19), gb: 1.1,
                 from: "mosswood.example"),
            file("Choir recordings.zip", "~/Documents", opened: day(2025, 3, 8), created: day(2025, 3, 6), gb: 1.0),
            file("Garden time-lapse.mov", "~/Movies", opened: day(2025, 12, 1), created: day(2025, 5, 2), gb: 1.0),
        ]
        return LargeFilesReport(
            totals: SectionTotals(foundBytes: 24_600_000_000, safeBytes: 0, reviewBytes: 24_600_000_000, items: files.count),
            headline: headline(items: files.count, minimumBytes: 1_000_000_000, minimumDays: 365),
            files: files, minimumBytes: 1_000_000_000, minimumDays: 365)
    }

    /// The three rows the picture shows ticked: 1.9, 3.3 and 1.1 GB, 6.3 GB together.
    public static let demoTicked: Set<String> = [
        "/Users/you/Downloads/Pixelbarn 3 Installer.dmg",
        "/Users/you/Movies/Screen Recording 2025-02-11.mov",
        "/Users/you/Downloads/Orchard Quest Setup.dmg",
    ]
}
