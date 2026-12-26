import Foundation
import Testing
@testable import SauberCore

@Suite struct DeveloperReportTests {
    @Test func theSampleDataAddsUp() {
        let demo = DeveloperReport.demo()
        #expect(demo.totals.foundBytes == 267_800_000_000)
        #expect(demo.totals.safeBytes == 164_700_000_000)
        #expect(demo.totals.reviewBytes == 103_100_000_000)
        #expect(demo.totals.items == 961)
        #expect(demo.headline == "Simulators, package caches, stale build folders")
        #expect(demo.areasWithFindings == 6)
        #expect(demo.groups.map(\.title) == ["Package caches", "Containers", "Xcode", "Build folders", "Git worktrees", "AI tools"])
    }

    @Test func demoRowsReadWell() throws {
        let demo = DeveloperReport.demo()
        let selection = demo.defaultSelection()
        func selected(_ id: DeveloperGroupID) -> Int64 {
            demo.group(id)?.rows.reduce(0) { $0 + $1.bytes(selection[$1.id] ?? .nothing) } ?? -1
        }
        #expect(demo.group(.packageCaches)?.totalBytes == 28_500_000_000)
        #expect(selected(.packageCaches) == 28_500_000_000)
        #expect(demo.group(.containers)?.totalBytes == 21_200_000_000)
        #expect(selected(.containers) == 5_300_000_000)
        #expect(demo.group(.xcode)?.totalBytes == 66_400_000_000)
        #expect(selected(.xcode) == 42_700_000_000)
        #expect(demo.group(.buildFolders)?.totalBytes == 104_200_000_000)
        #expect(selected(.buildFolders) == 57_600_000_000)
        #expect(demo.group(.worktrees)?.totalBytes == 30_100_000_000)
        #expect(selected(.worktrees) == 28_700_000_000)
        #expect(demo.group(.aiTools)?.totalBytes == 17_400_000_000)
        #expect(selected(.aiTools) == 1_900_000_000)

        #expect(demo.group(.packageCaches)?.rows.map(\.title) == [
            "Gradle", "uv", "Playwright browsers", "Cargo registry",
        ])
        #expect(demo.group(.packageCaches)?.rows.map(\.detail) == [
            "~/.gradle/caches", "uv cache clean", "~/Library/Caches/ms-playwright", "~/.cargo/registry/cache",
        ])
        let simulators = try #require(demo.row("xcode.simulators"))
        #expect(simulators.detail == "9 of 15 devices not booted in 60 days")
        #expect(simulators.staleBytes == 28_900_000_000)
        #expect(simulators.totalBytes == 46_200_000_000)
        #expect(simulators.coverage(selection["xcode.simulators"] ?? .nothing) == .part)
        let target = try #require(demo.row("build.target"))
        #expect(target.detail == "Rust · 10 projects")
        #expect(target.staleBytes == 22_900_000_000)
        #expect(target.totalBytes == 39_600_000_000)
        #expect(demo.rows.filter(\.holdsData).map(\.title) == [
            "Containers that stopped long ago", "Stopped Colima profiles", "Model downloads", "Session history",
        ])
        // The containers panel: 4.9 and 0.4 GB selected; 0.8 and 15.1 GB not.
        let containers = try #require(demo.group(.containers))
        #expect(containers.rows.map(\.totalBytes) == [
            4_900_000_000, 400_000_000, 800_000_000, 15_100_000_000,
        ])
        #expect(containers.rows.map { selection[$0.id] } == [.all, .all, .nothing, .nothing])
        #expect(containers.rows.prefix(2).map(\.detail) == ["docker image prune", "docker container rm -v <id>"])
        // The worktrees panel: what is merged goes, what has unsaved files cannot be selected.
        let worktrees = try #require(demo.group(.worktrees))
        #expect(worktrees.rows.map { selection[$0.id] } == [.all, .all, .all, .nothing])
        #expect(worktrees.rows.map(\.blocked) == [nil, nil, nil, "Unsaved work"])
    }

    @Test func rowsThatHoldDataAreNeverSelectedForTheUser() {
        let demo = DeveloperReport.demo()
        for scope in SauberSettings.DeveloperScope.allCases {
            let selection = demo.defaultSelection(scope: scope)
            for row in demo.rows where row.holdsData || !row.safe {
                #expect(selection[row.id] == DeveloperSelection.nothing, "\(row.title) in \(scope)")
            }
        }
        let requests = demo.defaultCleanRequests()
        #expect(!requests.contains { $0.id.hasPrefix("containers.volumes") || $0.id.hasPrefix("containers.colima") })
        #expect(!requests.contains { $0.id.hasPrefix("ai.sessions") || $0.id.hasPrefix("ai.models") })
        #expect(!requests.contains { $0.method == .trash })
    }

    @Test func everythingSelectsTheFreshPartOnlyWhereItRebuildsItself() throws {
        var demo = DeveloperReport.demo()
        demo.scope = .everything
        demo.retotal()
        let selection = demo.defaultSelection()
        // Build folders rebuild themselves entirely.
        #expect(selection["build.target"] == .all)
        #expect(selection["build.nodeModules"] == .all)
        // The newest device support of each platform stays, whatever the scope.
        #expect(selection["xcode.deviceSupport"] == .stale)
        // A simulator somebody booted last week holds apps and their data.
        #expect(selection["xcode.simulators"] == .stale)
        #expect(selection["ai.models"] == DeveloperSelection.nothing)
        #expect(demo.totals.foundBytes == 267_800_000_000)
        // 164.7 GB plus the fresh build folders (46.6 GB).
        #expect(demo.totals.safeBytes == 211_300_000_000)
        #expect(demo.totals.reviewBytes == 56_500_000_000)
    }

    @Test func aClickGoesFromNothingToTheStalePartToAllOfIt() throws {
        let demo = DeveloperReport.demo()
        let partial = try #require(demo.row("build.target"))
        #expect(partial.nextSelection(after: .nothing) == .stale)
        #expect(partial.nextSelection(after: .stale) == .all)
        #expect(partial.nextSelection(after: .all) == DeveloperSelection.nothing)

        // A row that is stale all through has only two states.
        let whole = try #require(demo.row("packages.gradle"))
        #expect(whole.defaultSelection(scope: .staleOnly) == .all)
        #expect(whole.nextSelection(after: .nothing) == .all)
        #expect(whole.nextSelection(after: .all) == DeveloperSelection.nothing)
        #expect(whole.normalized(.stale) == .all)

        // A row that cannot be cleaned right now cannot be selected.
        var blocked = whole
        blocked.blocked = "Android Studio is open"
        #expect(blocked.defaultSelection(scope: .everything) == DeveloperSelection.nothing)
        #expect(blocked.nextSelection(after: .nothing) == DeveloperSelection.nothing)
    }

    @Test func removingPartsDropsEmptyRowsAndRetotals() throws {
        let demo = DeveloperReport.demo()
        let selected = demo.selectedParts(demo.defaultSelection())
        let left = demo.removing(partIDs: Set(selected.map(\.id)))
        #expect(left.totals.foundBytes == 103_100_000_000)
        #expect(left.totals.safeBytes == 0)
        #expect(left.group(.packageCaches) == nil)
        #expect(left.row("xcode.derivedData") == nil)
        // The fresh half of a partial row stays, unselected.
        let target = try #require(left.row("build.target"))
        #expect(target.staleBytes == 0)
        #expect(target.totalBytes == 16_700_000_000)
        #expect(target.defaultSelection(scope: .staleOnly) == DeveloperSelection.nothing)
    }

    @Test func whatIsInUseIsNotInAPlainListOfRequests() {
        var demo = DeveloperReport.demo()
        #expect(demo.defaultCleanRequests().contains { $0.id == "packages.gradle" })
        demo.partsInUse = ["packages.gradle"]
        #expect(!demo.defaultCleanRequests().contains { $0.id == "packages.gradle" })
        #expect(demo.defaultCleanRequests().contains { $0.id == "packages.uv" })
        // The cleaner stops the daemon itself, so the row stays selected.
        #expect(demo.defaultSelection()["packages.gradle"] == .all)
    }

    @Test func aReportSurvivesEncoding() throws {
        let demo = DeveloperReport.demo()
        let data = try JSONEncoder().encode(demo)
        let back = try JSONDecoder().decode(DeveloperReport.self, from: data)
        #expect(back.totals == demo.totals)
        #expect(back.groups == demo.groups)
    }

    @Test func theDemoNeverReadsTheDiskOrStartsATool() async throws {
        let context = AppContext.demo(developer: true)
        let report = await DeveloperScanner(context: context).scan()
        #expect(report.totals == DeveloperReport.demo().totals)
        let summary = await DeveloperCleaner(context: context).clean(report, selection: report.defaultSelection())
        #expect(summary.freedBytes == 0)
        #expect(summary.outcomes.isEmpty)
        #expect(await DeveloperTools(env: context.env).attempt("xcrun", ["simctl", "list"]) == nil)
    }
}
