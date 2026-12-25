import Foundation
import Testing
@testable import SauberCore

@Suite struct HelperJunkPlanTests {
    /// A stand-in /Library and /private/var/log with things that go and things that stay.
    private func disk() throws -> MaintenanceFixture {
        let fx = try MaintenanceFixture()
        // Caches that go.
        try fx.file("/Library/Caches/com.vendor.app/blob.bin", bytes: 64_000)
        try fx.file("/Library/Caches/com.vendor.app/deep/er/blob.bin", bytes: 16_000)
        try fx.file("/Library/Caches/loose-cache.db", bytes: 8_000)
        // Caches that stay.
        try fx.file("/Library/Caches/ColorSync/profiles.bin")
        try fx.file("/Library/Caches/Desktop Pictures/lock.png")
        try fx.file("/Library/Caches/com.apple.iconservices.store/icons.bin")
        try fx.file("/Library/Caches/com.apple.amsengagementd.classicdatavault/vault.bin")
        try fx.file("/Library/Caches/.hidden")
        // The user's own files, reachable only through links.
        try fx.file("/Users/tester/Documents/thesis.txt")
        try fx.file("/Users/tester/Documents/old.log", daysOld: 40)
        try fx.link("/Library/Caches/link-to-documents", to: "/Users/tester/Documents")
        try fx.link("/Library/Caches/com.vendor.app/escape", to: "/Users/tester/Documents")
        // Logs: old ones go, new ones and things that are not logs stay.
        try fx.file("/Library/Logs/old.log", bytes: 12_000, daysOld: 10)
        try fx.file("/Library/Logs/new.log", daysOld: 1)
        try fx.file("/Library/Logs/DiagnosticReports/crash.ips", bytes: 12_000, daysOld: 30)
        try fx.file("/Library/Logs/DiagnosticReports/today.ips")
        try fx.file("/private/var/log/system.log.3.gz", bytes: 4_096, daysOld: 9)
        try fx.file("/private/var/log/system.log")
        try fx.file("/private/var/log/CDIS.custom", daysOld: 60)
        try fx.link("/private/var/log/linked", to: "/Users/tester/Documents")
        return fx
    }

    @Test func measuringFindsTheListAndChangesNothing() throws {
        let fx = try disk()
        defer { fx.cleanUp() }
        let found = HelperJunkPlan(root: fx.root).measure()

        #expect(found.items.map(\.path) == [
            "/Library/Caches/com.vendor.app", "/Library/Caches/loose-cache.db", "/Library/Logs", "/private/var/log",
        ])
        #expect(found.items.map(\.kind) == [.cache, .cache, .logs, .logs])
        // The link inside the cache counts as one item; what it points to is not counted.
        #expect(found.items[0].files == 3)
        #expect(found.items[0].bytes >= 80_000)
        #expect(found.items[2].files == 2)
        #expect(found.items[3].files == 1)
        #expect(found.failures.isEmpty)
        #expect(found.bytes == found.items.reduce(0) { $0 + $1.bytes })
        #expect(found.lines.split(separator: "\n").count == 4)
        #expect(found.lines.hasPrefix("\(found.items[0].bytes)\t/Library/Caches/com.vendor.app"))

        for path in ["/Library/Caches/com.vendor.app/blob.bin", "/Library/Caches/loose-cache.db", "/Library/Logs/old.log",
                     "/private/var/log/system.log.3.gz"] {
            #expect(fx.exists(path))
        }
    }

    @Test func cleaningRemovesTheListAndNothingElse() throws {
        let fx = try disk()
        defer { fx.cleanUp() }
        let plan = HelperJunkPlan(root: fx.root)
        let measured = plan.measure()
        let done = plan.clean()

        #expect(done.failures.isEmpty)
        #expect(done.bytes == measured.bytes)
        #expect(done.files == measured.files)

        // Gone: the caches and the old logs.
        for path in ["/Library/Caches/com.vendor.app", "/Library/Caches/loose-cache.db", "/Library/Logs/old.log",
                     "/Library/Logs/DiagnosticReports/crash.ips", "/private/var/log/system.log.3.gz"] {
            #expect(!fx.exists(path), "\(path) should be gone")
        }
        // Still there: kept caches, hidden files, links, new logs, files that are not logs,
        // the folders themselves, and everything a link points to.
        for path in [
            "/Library/Caches", "/Library/Caches/ColorSync/profiles.bin", "/Library/Caches/Desktop Pictures/lock.png",
            "/Library/Caches/com.apple.iconservices.store/icons.bin",
            "/Library/Caches/com.apple.amsengagementd.classicdatavault/vault.bin", "/Library/Caches/.hidden",
            "/Library/Caches/link-to-documents", "/Users/tester/Documents/thesis.txt", "/Users/tester/Documents/old.log",
            "/Library/Logs/new.log", "/Library/Logs/DiagnosticReports", "/Library/Logs/DiagnosticReports/today.ips",
            "/private/var/log/system.log", "/private/var/log/CDIS.custom", "/private/var/log/linked",
        ] {
            #expect(fx.exists(path), "\(path) should still be there")
        }

        // A second pass finds nothing left to do.
        #expect(plan.measure().items.isEmpty)
    }

    @Test func aLogFolderThatIsALinkIsLeftAlone() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Users/tester/Documents/notes.log", daysOld: 90)
        try fx.link("/Library/Logs", to: "/Users/tester/Documents")
        try fx.link("/Library/Caches", to: "/Users/tester/Documents")
        let done = HelperJunkPlan(root: fx.root).clean()
        #expect(done.items.isEmpty)
        #expect(fx.exists("/Users/tester/Documents/notes.log"))
    }

    @Test func aMissingDiskIsNotAnError() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let found = HelperJunkPlan(root: fx.root).measure()
        #expect(found.items.isEmpty)
        #expect(found.bytes == 0)
        #expect(found.failures.isEmpty)
    }

    @Test func theAgeLimitIsAWeek() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Library/Logs/six.log", daysOld: 6)
        try fx.file("/Library/Logs/eight.log", daysOld: 8)
        _ = HelperJunkPlan(root: fx.root).clean()
        #expect(fx.exists("/Library/Logs/six.log"))
        #expect(!fx.exists("/Library/Logs/eight.log"))
    }

    @Test func logNamesAreRecognised() {
        for name in ["system.log", "keybagd.log.0", "install.log.2.gz", "wifi-12-25.asl", "Crash_2026-12-01.ips",
                     "daemon.out", "old.log.bz2", "Kernel.panic", "app.LOG"] {
            #expect(HelperJunkPlan.looksLikeLog(name), "\(name) is a log")
        }
        for name in ["CDIS.custom", "README", "log", ".log", ".DS_Store", "settings.plist", "database.sqlite", "notes.txt"] {
            #expect(!HelperJunkPlan.looksLikeLog(name), "\(name) is not a log")
        }
    }

    @Test func keptCachesAreRecognised() {
        for name in ["ColorSync", "Desktop Pictures", "com.apple.iconservices.store", ".DS_Store",
                     "com.apple.amsengagementd.classicdatavault", AppInfo.helperLabel] {
            #expect(HelperJunkPlan.isKeptCache(name), "\(name) stays")
        }
        for name in ["com.vendor.app", "com.apple.aned", "Homebrew"] {
            #expect(!HelperJunkPlan.isKeptCache(name), "\(name) goes")
        }
    }
}

@Suite struct SecureFolderTests {
    @Test func openingRefusesALinkOnTheWay() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.folder("/Library/Caches")
        try fx.folder("/Users/tester/Real/Caches")
        try fx.link("/Linked", to: "/Users/tester/Real")

        #expect(SecureFolder.open("/Library/Caches", below: fx.root) != nil)
        #expect(SecureFolder.open("/Linked/Caches", below: fx.root) == nil)
        #expect(SecureFolder.open("/Linked", below: fx.root) == nil)
        #expect(SecureFolder.open("/Library/Missing", below: fx.root) == nil)
    }

    @Test func aFileIsNotAFolder() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Library/file")
        #expect(SecureFolder.open("/Library/file", below: fx.root) == nil)
    }

    @Test func namesAreListedInOrderWithHiddenOnes() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Library/Caches/b")
        try fx.file("/Library/Caches/a")
        try fx.file("/Library/Caches/.c")
        let folder = try #require(SecureFolder.open("/Library/Caches", below: fx.root))
        #expect(folder.names() == [".c", "a", "b"])
        #expect(folder.path == "/Library/Caches")
    }

    @Test func removingALinkLeavesWhatItPointsTo() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Users/tester/Documents/thesis.txt")
        try fx.link("/Library/Caches/link", to: "/Users/tester/Documents")
        try fx.link("/Library/Caches/tree/inner/link", to: "/Users/tester/Documents")
        try fx.file("/Library/Caches/tree/inner/file", bytes: 20_000)
        let folder = try #require(SecureFolder.open("/Library/Caches", below: fx.root))

        let link = folder.remove("link")
        #expect(link.items == 1)
        #expect(link.failures.isEmpty)
        #expect(!fx.exists("/Library/Caches/link"))

        let measured = folder.measure("tree")
        let tree = folder.remove("tree")
        #expect(tree.items == 2)
        #expect(tree.bytes == measured.bytes)
        #expect(tree.bytes >= 20_000)
        #expect(tree.failures.isEmpty)
        #expect(!fx.exists("/Library/Caches/tree"))
        #expect(fx.exists("/Users/tester/Documents/thesis.txt"))
    }

    @Test func namesThatAreNotOneStepAreRefused() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Library/Caches/inner/file")
        try fx.file("/Library/outside")
        let folder = try #require(SecureFolder.open("/Library/Caches", below: fx.root))
        for name in ["..", ".", "", "inner/file", "../outside"] {
            #expect(folder.status(of: name) == nil)
            #expect(folder.subfolder(name) == nil)
            let removed = folder.remove(name)
            #expect(removed.items == 0)
        }
        #expect(fx.exists("/Library/outside"))
        #expect(fx.exists("/Library/Caches/inner/file"))
    }

    @Test func removingSomethingThatIsGoneIsNotAFailure() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.folder("/Library/Caches")
        let folder = try #require(SecureFolder.open("/Library/Caches", below: fx.root))
        #expect(folder.remove("nothing") == SecureTally())
        #expect(folder.measure("nothing") == SecureTally())
    }
}
