import Foundation

/// What a file is, told from its name alone. Large & Old Files and Duplicates show it in
/// their "Kind" column and use it to choose an icon and a sentence of advice.
public enum FileKind: String, Codable, Sendable, CaseIterable {
    case diskImage
    case video
    case archive
    case databaseDump
    case database
    case installer
    case modelWeights
    case data
    case designFile
    case pdf
    case presentation
    case photo
    case document
    case spreadsheet
    case audio
    case log
    case other

    /// The words in the Kind column.
    public var title: String {
        switch self {
        case .diskImage: L("Disk image")
        case .video: L("Video")
        case .archive: L("Archive")
        case .databaseDump: L("Database dump")
        case .database: L("Database")
        case .installer: L("Installer")
        case .modelWeights: L("Model weights")
        case .data: L("Data")
        case .designFile: L("Design file")
        case .pdf: "PDF"
        case .presentation: L("Presentation")
        case .photo: L("Photo")
        case .document: L("Document")
        case .spreadsheet: L("Spreadsheet")
        case .audio: L("Audio")
        case .log: L("Log")
        case .other: L("Other")
        }
    }

    /// The kind of a file called `name`. Only the last extension counts, so "a.tar.gz" is an
    /// archive.
    public static func of(_ name: String) -> FileKind {
        byExtension[(name as NSString).pathExtension.lowercased()] ?? .other
    }

    /// The Kind column for a file called `name`: the kind's title, or "XYZ file" for a type
    /// Sauber has no name for.
    public static func title(for name: String) -> String {
        let kind = of(name)
        guard kind == .other else { return kind.title }
        let ext = (name as NSString).pathExtension
        return ext.isEmpty || ext.count > 8 ? L("File") : L("\(ext.uppercased()) file")
    }

    /// Disk images that are the disk of a virtual machine rather than something to mount.
    public static let virtualDiskExtensions: Set<String> = ["qcow2", "qcow", "vmdk", "vdi", "vhd", "vhdx", "hdd", "raw"]

    /// Image types the similar-photo search looks at.
    public static let photoExtensions: Set<String> = Set(extensions[.photo] ?? [])

    private static let extensions: [FileKind: [String]] = [
        .diskImage: ["iso", "dmg", "img", "sparseimage", "sparsebundle", "cdr", "toast", "wim",
                     "qcow2", "qcow", "vmdk", "vdi", "vhd", "vhdx", "hdd", "raw"],
        .video: ["mov", "mp4", "m4v", "mkv", "avi", "webm", "wmv", "flv", "mpg", "mpeg", "mts", "m2ts", "3gp", "mxf",
                 "braw", "r3d"],
        .archive: ["zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "zst", "7z", "rar", "xip", "cpio",
                   "lz4", "lzma", "z", "aar", "jar", "war"],
        .databaseDump: ["sql", "dump", "pgdump", "bak", "bson", "dmp"],
        .database: ["sqlite", "sqlite3", "db", "mdb", "accdb", "realm", "duckdb"],
        .installer: ["pkg", "mpkg", "msi", "exe", "deb", "rpm", "apk", "ipa", "appimage", "appx"],
        .modelWeights: ["gguf", "ggml", "safetensors", "ckpt", "pt", "pth", "onnx", "mlmodel", "tflite"],
        .data: ["parquet", "csv", "tsv", "json", "jsonl", "ndjson", "xml", "npy", "npz", "h5", "hdf5", "feather",
                "arrow", "avro", "orc", "pkl", "pickle", "mat", "sav", "dta", "rds", "rdata", "bin", "dat",
                "tfrecord"],
        .designFile: ["sketch", "fig", "psd", "psb", "ai", "xd", "afdesign", "afphoto", "afpub", "indd", "blend",
                      "c4d", "dwg", "procreate", "kra", "xcf"],
        .pdf: ["pdf"],
        .presentation: ["key", "ppt", "pptx", "odp"],
        .photo: ["heic", "heif", "jpg", "jpeg", "png", "tif", "tiff", "gif", "bmp", "webp", "avif", "dng", "cr2",
                 "cr3", "nef", "arw", "raf", "orf", "rw2"],
        .document: ["doc", "docx", "pages", "txt", "rtf", "md", "odt", "tex", "epub"],
        .spreadsheet: ["xls", "xlsx", "numbers", "ods"],
        .audio: ["mp3", "m4a", "wav", "aiff", "aif", "flac", "aac", "ogg", "opus", "caf", "wma", "mid", "midi"],
        .log: ["log", "out"],
    ]

    private static let byExtension: [String: FileKind] = {
        var map: [String: FileKind] = [:]
        for (kind, list) in extensions {
            for ext in list { map[ext] = kind }
        }
        return map
    }()
}

/// Small phrases both sections build their sentences from.
public enum FilePhrases {
    /// A size threshold as it reads in a sentence: "1 GB", "500 MB", "2.5 GB".
    public static func sizeFloor(_ bytes: Int64, units: ByteUnits = .decimal) -> String {
        let (value, unit) = ByteFormat.parts(bytes, units: units)
        let trimmed = value.hasSuffix(".0") ? String(value.dropLast(2)) : value
        return "\(trimmed) \(unit)"
    }

    /// A number of days as a length of time: "a year", "6 months", "45 days".
    public static func age(days: Int) -> String {
        let (n, unit) = ageParts(days)
        if n == 1 {
            return switch unit {
            case .year: L("a year")
            case .month: L("a month")
            case .day: L("a day")
            }
        }
        return ageCounted(n, unit)
    }

    /// The same with a numeral, for a menu: "1 year", "6 months", "45 days".
    public static func ageCounted(days: Int) -> String {
        let (n, unit) = ageParts(days)
        return ageCounted(n, unit)
    }

    private enum AgeUnit { case year, month, day }

    /// Each unit is a sentence part of its own, so that a language can use its own forms
    /// for one and for many.
    private static func ageCounted(_ n: Int, _ unit: AgeUnit) -> String {
        switch unit {
        case .year: L("\(n) years")
        case .month: L("\(n) months")
        case .day: L("\(n) days")
        }
    }

    private static func ageParts(_ days: Int) -> (Int, AgeUnit) {
        let d = max(days, 0)
        if d >= 365, d % 365 == 0 { return (d / 365, .year) }
        if d >= 30, d < 365, d % 30 == 0 { return (d / 30, .month) }
        return (d, .day)
    }
}
