import Foundation
import Testing
@testable import SauberCore

@Suite struct SemanticVersionTests {
    @Test func readsVersionsWithAndWithoutV() {
        #expect(SemanticVersion("1.5.0")?.description == "1.5.0")
        #expect(SemanticVersion("v1.5.0") == SemanticVersion("1.5.0"))
        #expect(SemanticVersion(" 1.5.0\n") == SemanticVersion("1.5.0"))
        #expect(SemanticVersion("1.5.0-rc.1")?.prerelease == ["rc", "1"])
        #expect(SemanticVersion("1.5.0+build.7") == SemanticVersion("1.5.0"))
    }

    @Test func refusesWhatIsNotAVersion() {
        for text in ["", "1.5", "1.5.0.1", "1.x.0", "dev", "1.5.0-", "1.5.0-rc..1", "1.5.0-rc_1", "-1.5.0", "v", "1.5.0+", "1.5.0+/../../x"] {
            #expect(SemanticVersion(text) == nil, "\(text) is not a version")
        }
    }

    @Test func ordersAsSemverDoes() throws {
        let ordered = ["0.0.0-dev", "0.9.9", "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0", "1.0.1", "1.10.0", "2.0.0"]
        let versions = try ordered.map { try #require(SemanticVersion($0)) }
        for (lower, higher) in zip(versions, versions.dropFirst()) {
            #expect(lower < higher, "\(lower) is below \(higher)")
            #expect(!(higher < lower))
        }
        // A number is below a word in the pre-release part.
        #expect(try #require(SemanticVersion("1.0.0-1")) < #require(SemanticVersion("1.0.0-alpha")))
    }

    @Test func newerThan() {
        let cases: [(String, String, Bool)] = [
            ("0.2.0", "0.1.9", true), ("v1.0.0", "0.9.9", true), ("0.1.0", "0.1.0", false),
            ("0.1.0", "0.1.0-rc1", true), ("0.1.0-rc2", "0.1.0", false), ("0.10.0", "0.9.0", true),
            ("1.5.0", "v1.4.2", true), ("1.4.2", "1.5.0", false),
            // A current version that is not one is older than any release.
            ("0.1.0", "dev", true),
            // A candidate that is not a version is never newer.
            ("dev", "0.1.0", false), ("", "0.1.0", false), ("latest", "0.1.0", false),
        ]
        for (candidate, current, expected) in cases {
            #expect(UpdateVersion.isNewer(candidate, than: current) == expected, "\(candidate) newer than \(current)")
        }
    }

    @Test func aDevelopmentBuildIsNeverNewerAndOlderThanAnyRelease() {
        #expect(UpdateVersion.isDevelopment("0.0.0-dev"))
        #expect(UpdateVersion.isDevelopment(AppInfo.version), "tests run outside the app")
        #expect(!UpdateVersion.isDevelopment("0.0.0"))
        #expect(!UpdateVersion.isNewer("0.0.0-dev", than: "0.0.0-dev"))
        #expect(!UpdateVersion.isNewer("0.0.0-dev", than: "0.0.0-alpha"))
        #expect(!UpdateVersion.isNewer("0.0.0-dev", than: "not a version"))
        #expect(UpdateVersion.isNewer("0.0.0", than: "0.0.0-dev"))
        #expect(UpdateVersion.isNewer("0.0.1-rc.1", than: "0.0.0-dev"))
        #expect(UpdateVersion.isNewer("0.0.0-alpha", than: "0.0.0-dev"))
    }
}

@Suite struct ReleaseTests {
    @Test func decodesGitHubsAnswer() throws {
        let signed = SignedRelease(version: "1.5.0")
        let release = try Release.decode(signed.json)
        #expect(release.tag == "v1.5.0")
        #expect(release.version == "1.5.0")
        #expect(release.pageURL == "https://github.com/\(AppInfo.repository)/releases/tag/v1.5.0")
        #expect(release.publishedAt == ISO8601DateFormatter().date(from: "2026-12-23T10:00:00Z"))
        #expect(release.assets.count == 3)
        let image = try #require(release.diskImage)
        #expect(image.name == "Sauber-1.5.0.dmg")
        #expect(image.apiURL == signed.address(1))
        #expect(image.bytes == Int64(signed.image.count))
        #expect(release.asset("checksums.txt")?.apiURL == signed.address(2))
        #expect(release.asset("checksums.txt.sig") != nil)
        #expect(release.asset("Sauber-1.4.2.dmg") == nil)
    }

    @Test func toleratesWhatGitHubLeavesOut() throws {
        let release = try Release.decode(Data(#"{"tag_name":"v2.0.0","body":null,"published_at":null}"#.utf8))
        #expect(release.version == "2.0.0")
        #expect(release.assets.isEmpty)
        #expect(release.notes.isEmpty)
        #expect(release.publishedAt == nil)
        #expect(release.diskImage == nil)
    }

    @Test func refusesAnswersThatAreNotARelease() {
        #expect(throws: UpdateError.self) { try Release.decode(Data("<html>Not Found</html>".utf8)) }
        #expect(throws: UpdateError.self) { try Release.decode(Data(#"{"message":"Not Found"}"#.utf8)) }
        #expect(throws: UpdateError.self) { try Release.decode(Data(#"{"tag_name":"nightly"}"#.utf8)) }
        // A tag ends up in file names: nothing that could lead out of a folder passes.
        for tag in ["v1.5.0+/../../../Documents/x", "v1.5.0 ", "v1.5.0-../x"] {
            #expect(throws: UpdateError.self) { try Release.decode(Data(#"{"tag_name":"\#(tag)"}"#.utf8)) }
        }
        #expect(throws: UpdateError.tooLarge("GitHub's answer")) {
            try Release.decode(Data(count: Release.maximumBytes + 1))
        }
    }

    @Test func assetNamesMatchTheReleaseScript() {
        #expect(UpdateAssets.diskImage(version: "1.5.0") == "Sauber-1.5.0.dmg")
        #expect(UpdateAssets.checksums == "checksums.txt")
        #expect(UpdateAssets.signature == "checksums.txt.sig")
        #expect(UpdateAssets.appName == "Sauber.app")
    }

    @Test func notesBecomeShortLines() throws {
        let release = try Release.decode(SignedRelease().json)
        #expect(release.noteLines == ["Developer finds Bun and Bazel caches.", "Faster scans of node_modules."])
        let prose = Release(tag: "v1.0.0", notes: "# Sauber 1.0\n\nThe first release.\n\nIt cleans.")
        #expect(prose.noteLines == ["The first release.", "It cleans."])
    }

    @Test func theSampleReleaseReadsWell() {
        let now = Date()
        let demo = Release.demo(now: now)
        #expect(demo.version == "1.5.0")
        #expect(demo.noteLines == [
            "Large & Old Files shows a picture of each file.",
            "Duplicates can replace extra copies with clones, so every file stays.",
            "Faster scans of folders with many small files.",
        ])
        #expect(UpdateWording.released(demo, now: now) == "Released 23 Dec · 18 MB")
        #expect(demo.asset(UpdateAssets.checksums) != nil)
        #expect(demo.asset(UpdateAssets.signature) != nil)
    }
}

@Suite struct UpdateWordingTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func saysWhenInPlainWords() {
        let now = date(2026, 12, 25, 12, 0)
        #expect(UpdateWording.when(date(2026, 12, 25, 9, 41), now: now, calendar: calendar) == "today at 09:41")
        #expect(UpdateWording.when(date(2026, 12, 24, 18, 2), now: now, calendar: calendar) == "yesterday at 18:02")
        #expect(UpdateWording.when(date(2026, 3, 3, 9, 41), now: now, calendar: calendar) == "3 Mar at 09:41")
        #expect(UpdateWording.when(date(2025, 3, 3, 9, 41), now: now, calendar: calendar) == "3 Mar 2025 at 09:41")
        #expect(UpdateWording.lastChecked(date(2026, 12, 25, 9, 41), now: now, calendar: calendar) == "Last checked today at 09:41")
        #expect(UpdateWording.lastChecked(nil) == "Not checked yet")
        #expect(UpdateWording.capitalised("today at 09:44") == "Today at 09:44")
    }

    @Test func theUpdatedSentenceReadsWell() {
        let now = date(2026, 12, 25, 12, 0)
        let done = InstalledUpdate(from: "1.4.2", to: "1.5.0", date: date(2026, 12, 25, 9, 44))
        #expect(UpdateWording.updated(done, now: now, calendar: calendar)
            == "This is the newest version. Updated today at 09:44 from 1.4.2.")
    }

    @Test func releasedLeavesOutWhatIsUnknown() {
        let now = date(2026, 12, 25, 12, 0)
        var release = Release(tag: "v1.5.0", publishedAt: date(2026, 12, 23, 10, 0))
        #expect(UpdateWording.released(release, now: now, calendar: calendar) == "Released 23 Dec")
        release.assets = [ReleaseAsset(name: "Sauber-1.5.0.dmg", apiURL: "", bytes: 18_000_000)]
        #expect(UpdateWording.released(release, now: now, calendar: calendar) == "Released 23 Dec · 18 MB")
        release.publishedAt = nil
        #expect(UpdateWording.released(release, now: now, calendar: calendar) == "18 MB")
    }
}
