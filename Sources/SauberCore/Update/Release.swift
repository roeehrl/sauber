import Foundation

/// One file attached to a release.
public struct ReleaseAsset: Sendable, Codable, Equatable {
    public var name: String
    /// The file through GitHub's API: the address that works for a private repository.
    public var apiURL: String
    /// The file as a browser downloads it.
    public var downloadURL: String
    public var bytes: Int64

    public init(name: String, apiURL: String, downloadURL: String = "", bytes: Int64 = 0) {
        self.name = name
        self.apiURL = apiURL
        self.downloadURL = downloadURL
        self.bytes = bytes
    }
}

/// The parts of a GitHub release Sauber uses.
public struct Release: Sendable, Codable, Equatable {
    /// "v1.5.0"
    public var tag: String
    /// "1.5.0"
    public var version: String
    /// The release's page on GitHub.
    public var pageURL: String
    /// What the maintainer wrote about the release.
    public var notes: String
    public var publishedAt: Date?
    public var assets: [ReleaseAsset]

    public init(tag: String, pageURL: String = "", notes: String = "", publishedAt: Date? = nil, assets: [ReleaseAsset] = []) {
        self.tag = tag
        self.version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        self.pageURL = pageURL
        self.notes = notes
        self.publishedAt = publishedAt
        self.assets = assets
    }

    public func asset(_ name: String) -> ReleaseAsset? {
        assets.first { $0.name == name }
    }

    /// The disk image this release's app comes in.
    public var diskImage: ReleaseAsset? { asset(UpdateAssets.diskImage(version: version)) }

    /// The release notes as short lines: the list items if there are any, else the
    /// paragraphs. Headings and Markdown marks are dropped.
    public var noteLines: [String] {
        let lines = notes.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let bullets = lines.compactMap { line -> String? in
            for mark in ["- ", "* ", "• "] where line.hasPrefix(mark) { return String(line.dropFirst(mark.count)) }
            return nil
        }
        let chosen = bullets.isEmpty ? lines.filter { !$0.isEmpty && !$0.hasPrefix("#") } : bullets
        return chosen
            .map { $0.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The largest answer from GitHub that is read.
    public static let maximumBytes = 4 << 20

    /// Reads GitHub's "release" JSON.
    public static func decode(_ data: Data) throws -> Release {
        guard data.count <= maximumBytes else { throw UpdateError.tooLarge("GitHub's answer") }
        struct Wire: Decodable {
            struct Asset: Decodable {
                var name: String
                var url: String?
                var browser_download_url: String?
                var size: Int64?
            }
            var tag_name: String
            var html_url: String?
            var body: String?
            var published_at: String?
            var assets: [Asset]?
        }
        let wire: Wire
        do {
            wire = try JSONDecoder().decode(Wire.self, from: data)
        } catch {
            throw UpdateError.unreadableRelease(L("it is not a release"))
        }
        guard SemanticVersion(wire.tag_name) != nil, !wire.tag_name.contains(where: \.isWhitespace) else {
            throw UpdateError.unreadableRelease(L("\"\(String(wire.tag_name.prefix(40)))\" is not a version"))
        }
        return Release(
            tag: wire.tag_name,
            pageURL: wire.html_url ?? "",
            notes: wire.body ?? "",
            publishedAt: wire.published_at.flatMap { ISO8601DateFormatter().date(from: $0) },
            assets: (wire.assets ?? []).map {
                ReleaseAsset(name: $0.name, apiURL: $0.url ?? "", downloadURL: $0.browser_download_url ?? "", bytes: $0.size ?? 0)
            })
    }

    /// The release in the sample data: Sauber 1.5.0, 18 MB, released on 23 December.
    public static func demo(now: Date = Date()) -> Release {
        let year = Calendar.current.component(.year, from: now)
        let published = Calendar.current.date(from: DateComponents(year: year, month: 12, day: 23, hour: 10))
        let base = "https://api.github.com/repos/\(AppInfo.repository)/releases/assets"
        return Release(
            tag: "v1.5.0",
            pageURL: "https://github.com/\(AppInfo.repository)/releases/tag/v1.5.0",
            notes: """
                - Large & Old Files shows a picture of each file.
                - Duplicates can replace extra copies with clones, so every file stays.
                - Faster scans of folders with many small files.
                """,
            publishedAt: published,
            assets: [
                ReleaseAsset(name: "Sauber-1.5.0.dmg", apiURL: base + "/1", bytes: 18_000_000),
                ReleaseAsset(name: UpdateAssets.checksums, apiURL: base + "/2", bytes: 82),
                ReleaseAsset(name: UpdateAssets.signature, apiURL: base + "/3", bytes: 71),
            ])
    }
}

/// The names of the files every release carries (they match `scripts/release.sh`).
public enum UpdateAssets {
    public static let checksums = "checksums.txt"
    public static let signature = "checksums.txt.sig"

    public static func diskImage(version: String) -> String {
        "\(AppInfo.name)-\(version).dmg"
    }

    /// The app inside the disk image, and the name it is installed under.
    public static let appName = "\(AppInfo.name).app"
}
