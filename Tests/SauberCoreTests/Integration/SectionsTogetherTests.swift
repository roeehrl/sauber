import Foundation
import Testing
@testable import SauberCore

/// What must hold between the parts, not inside one of them.
@Suite struct SectionsTogetherTests {
    /// A home folder with something for both cleaning sections, in the places they share.
    private func home() throws -> TestHome {
        let h = try TestHome()
        for folder in ["go-build", "CocoaPods", "ms-playwright", "Yarn", "Homebrew/downloads", "com.example.app", "pip"] {
            try h.file("Library/Caches/\(folder)/data.bin", bytes: 12_000_000, daysOld: 20)
        }
        try h.file("Library/Logs/Example/a.log", bytes: 12_000_000, daysOld: 20)
        try h.file("Library/Developer/Xcode/DerivedData/App-abc/Build/x.o", bytes: 12_000_000, daysOld: 90)
        try h.file(".cargo/registry/cache/index/crate.crate", bytes: 12_000_000, daysOld: 20)
        return h
    }

    @Test func nothingIsListedByTwoSections() async throws {
        let h = try home()
        defer { h.remove() }
        let junk = await SystemJunkScanner(context: h.context).scan()
        let dev = await DeveloperScanner(context: h.context).scan()
        let a = junk.defaultCleanRequests().flatMap(\.paths).map(\.standardizedFileURL.path)
        let b = dev.defaultCleanRequests().flatMap(\.paths).map(\.standardizedFileURL.path)
        #expect(!a.isEmpty)
        #expect(!b.isEmpty)
        for x in a {
            for y in b {
                #expect(x != y && !x.hasPrefix(y + "/") && !y.hasPrefix(x + "/"), "\(x) and \(y)")
            }
        }
    }

    @Test func whatIsSelectedForTheUserPassesTheCheckpoint() async throws {
        let h = try home()
        defer { h.remove() }
        let context = h.context
        let requests = await SystemJunkScanner(context: context).scan().defaultCleanRequests()
            + DeveloperScanner(context: context).scan().defaultCleanRequests()
        let summary = await context.engine.run(requests, dryRun: true)
        #expect(summary.outcomes.flatMap(\.failures).isEmpty)
        #expect(summary.freedBytes > 0)
    }

    @Test func theCommandLineCleansBothSectionsAndNothingElse() async throws {
        let h = try home()
        defer { h.remove() }
        try h.file("Documents/thesis.txt")
        let outcome = await SectionScan.run(context: h.context, sections: SectionScan.cleaned)
        #expect(outcome.cleaners.count == 2)
        for cleaner in outcome.cleaners { _ = await cleaner(true) }
        #expect(h.exists("Library/Caches/com.example.app/data.bin"))
        for cleaner in outcome.cleaners { _ = await cleaner(false) }
        #expect(!h.exists("Library/Caches/com.example.app/data.bin"))
        #expect(!h.exists("Library/Developer/Xcode/DerivedData/App-abc"))
        #expect(h.exists("Documents/thesis.txt"))
    }
}

@Suite struct CheckpointLinkTests {
    @Test func aLinkInsideHomeIsNotFollowedEither() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Documents/Chrome/letter.txt")
        try h.folder("Library/Caches")
        try FileManager.default.createSymbolicLink(at: h.url("Library/Caches/Google"), withDestinationURL: h.url("Documents"))
        let safety = PathSafety(env: h.env)
        #expect(!safety.isSafe(h.url("Library/Caches/Google/Chrome"), method: .deleteContents))
        #expect(!safety.isSafe(h.url("Library/Caches/Google/Chrome/letter.txt"), method: .delete))
    }

    @Test func aToolIsNotRunOnAFolderWithAnExclusion() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/go-build/keep/a.bin")
        // A stand-in for `go` that would empty the cache.
        let go = try h.file("/bin/go")
        try "#!/bin/sh\nrm -rf '\(h.url("Library/Caches/go-build").path)'\n".write(to: go, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: go.path)
        let context = h.context(tools: [h.url("/bin")])
        context.settings.update { $0.exclusions = ["~/Library/Caches/go-build/keep"] }
        let summary = await context.engine.run([CleanRequest(
            id: "go", section: .developer, title: "Go", paths: [h.url("Library/Caches/go-build")],
            method: .command(tool: "go", arguments: ["clean", "-cache"]))])
        #expect(h.exists("Library/Caches/go-build/keep/a.bin"))
        #expect(summary.outcomes.first?.skipped != nil)
    }
}
