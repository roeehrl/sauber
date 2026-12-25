import Foundation

/// Rows of text set in columns, for a terminal.
enum TextTable {
    /// `rows` all have the same number of cells. Columns in `rightAligned` are set flush
    /// right, as figures are. The last column is never padded.
    static func render(_ rows: [[String]], rightAligned: Set<Int> = [], indent: String = "") -> [String] {
        guard let columns = rows.map(\.count).max(), columns > 0 else { return [] }
        var widths = [Int](repeating: 0, count: columns)
        for row in rows {
            for (i, cell) in row.enumerated() { widths[i] = max(widths[i], cell.count) }
        }
        return rows.map { row in
            var line = indent
            for (i, cell) in row.enumerated() {
                let last = i == row.count - 1
                let gap = String(repeating: " ", count: widths[i] - cell.count)
                if rightAligned.contains(i) {
                    line += gap + cell
                } else {
                    line += last ? cell : cell + gap
                }
                if !last { line += "  " }
            }
            // Empty cells at the end of a row leave spaces behind.
            while line.hasSuffix(" ") { line.removeLast() }
            return line
        }
    }
}

/// What `sauber` prints.
public enum CLIText {
    /// Stands in for a size where there is none.
    static let none = "–"

    /// A value as JSON: keys in a fixed order, dates as "2026-12-25T09:42:00Z".
    public static func json<Value: Encodable>(_ value: Value) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// "38 s", or "0.4 s" for something quick.
    static func duration(_ seconds: Double) -> String {
        let s = max(seconds, 0)
        return ByteFormat.number(s, decimals: s < 9.95 ? 1 : 0) + " s"
    }

    static func items(_ n: Int) -> String {
        "\(ByteFormat.count(n)) \(n == 1 ? "item" : "items")"
    }

    // MARK: - Scan

    /// The result of a scan as a table, one line per section, and a closing sentence.
    public static func scan(_ result: ScanResult, units: ByteUnits = .decimal) -> [String] {
        func size(_ bytes: Int64) -> String { ByteFormat.string(bytes, units: units) }
        let v = result.volume
        var lines = ["\(v.name): \(size(v.freeBytes)) free of \(size(v.totalBytes))", ""]

        var rows = [["Section", "Safe to clear", "Worth a look", ""]]
        for s in result.sections {
            // Only the sections that find space to clear have sizes worth a column.
            let sized = SectionScan.findsSpace.contains(s.section)
            var line = s.headline
            // The flag is added unless the headline already says the same thing.
            if let flag = s.attention?.text, !flag.isEmpty, !line.contains(flag) {
                line += line.isEmpty ? flag : " (\(flag))"
            }
            rows.append([
                s.title,
                sized && s.totals.safeBytes > 0 ? size(s.totals.safeBytes) : none,
                sized && s.totals.reviewBytes > 0 ? size(s.totals.reviewBytes) : none,
                line,
            ])
        }
        lines += TextTable.render(rows, rightAligned: [1, 2])
        lines.append("")

        let took = "Scanned in \(duration(result.seconds))."
        if result.safeBytes == 0, result.reviewBytes == 0 {
            lines.append("Nothing to clear. \(took)")
        } else {
            var parts: [String] = []
            if result.safeBytes > 0 { parts.append("\(size(result.safeBytes)) is safe to clear") }
            if result.reviewBytes > 0 { parts.append("\(size(result.reviewBytes)) is worth a look") }
            lines.append(parts.joined(separator: ", ") + ". \(took)")
        }
        if result.safeBytes > 0 {
            lines.append("Run \"sauber clean --dry-run\" to see what would be removed.")
        }
        return lines
    }

    // MARK: - Clean

    /// What `sauber clean` says when it is given neither `--dry-run` nor `--yes`.
    public static let cleanExplanation: [String] = [
        "sauber clean removes what a scan selects without being asked in System Junk and",
        "Developer: caches, logs and build leftovers that are recreated when they are needed.",
        "Nothing that holds data is ever selected.",
        "",
        "  sauber clean --dry-run   shows what would be removed and changes nothing",
        "  sauber clean --yes       removes it",
        "",
        "Nothing has been removed.",
    ]

    /// What a clean did, or with a dry run what it would do, one line per thing.
    public static func clean(_ summary: CleanSummary, units: ByteUnits = .decimal) -> [String] {
        func size(_ bytes: Int64) -> String { ByteFormat.string(bytes, units: units) }
        guard !summary.outcomes.isEmpty else {
            return [summary.dryRun ? "Nothing is selected to clean. Nothing has been changed." : "Nothing is selected to clean."]
        }
        var lines = [summary.dryRun ? "Would remove (nothing has been changed):" : "Removed:"]
        let rows = summary.outcomes.map { o -> [String] in
            let note: String
            if let skipped = o.skipped {
                note = "skipped: \(skipped)"
            } else if !o.failures.isEmpty, o.removedItems == 0 {
                note = "could not be removed"
            } else if !o.failures.isEmpty {
                note = "\(items(o.removedItems)), \(ByteFormat.count(o.failures.count)) could not be removed"
            } else {
                note = items(o.removedItems)
            }
            return [o.section.title, o.title, o.skipped == nil ? size(o.freedBytes) : none, note]
        }
        lines += TextTable.render(rows, rightAligned: [2], indent: "  ")
        if summary.dryRun {
            lines.append("Would free \(size(summary.freedBytes)) in \(items(summary.removedItems)).")
            if summary.freedBytes > 0 { lines.append("Run \"sauber clean --yes\" to remove it.") }
        } else {
            lines.append("Freed \(size(summary.freedBytes)), \(items(summary.removedItems)), in \(duration(summary.seconds)).")
        }
        return lines
    }

    /// One line for each path that could not be removed, for the error output.
    public static func failures(_ summary: CleanSummary) -> [String] {
        summary.outcomes.flatMap { o in o.failures.map { "\(o.title): \($0)" } }
    }
}
