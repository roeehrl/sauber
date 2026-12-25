import Foundation
import Testing
@testable import SauberCore

/// The once-a-day check and what it remembers.
@Suite struct DailyCheckTests {
    private let folder: TempFolder
    private let clock = TestClock()
    private let github = FakeGitHub()
    private let release = SignedRelease(version: "1.5.0")
    private let context: AppContext

    init() throws {
        folder = try TempFolder()
        context = fixtureContext(home: folder.home, clock: clock)
        try release.publish(on: github)
    }

    private func updater(current: String = "1.4.2") -> Updater {
        Updater(context: context, parts: UpdateParts(transport: github, tokens: MemoryTokenStore("ghp_token"), currentVersion: current))
    }

    private var fetches: Int { github.count(SignedRelease.latest) }

    @Test func nothingIsFetchedUntilTheUserAllowsIt() async {
        for setting in [SauberSettings.UpdateCheck.unanswered, .off] {
            context.settings.update { $0.updateCheck = setting }
            let result = await updater().dailyCheck()
            #expect(result.status == nil)
            #expect(!result.fetched)
            #expect(result.problem == nil)
        }
        #expect(fetches == 0)
        #expect(!FSScan.exists(context.paths.state.appendingPathComponent("update-check.json")))
    }

    @Test func checksAtMostOnceInADay() async throws {
        context.settings.update { $0.updateCheck = .on }
        let first = await updater().dailyCheck()
        #expect(first.fetched)
        #expect(first.status?.release.version == "1.5.0")
        #expect(first.status?.isNewer == true)
        #expect(first.status?.checkedAt == clock.date)
        #expect(fetches == 1)

        clock.advance(hours: 23.9)
        let second = await updater().dailyCheck()
        #expect(!second.fetched)
        #expect(second.status == first.status, "the answer comes from the state file")
        #expect(fetches == 1)

        clock.advance(hours: 0.2)
        let third = await updater().dailyCheck()
        #expect(third.fetched)
        #expect(third.status?.checkedAt == clock.date)
        #expect(fetches == 2)
    }

    @Test func theRememberedAnswerIsUnderState() async throws {
        context.settings.update { $0.updateCheck = .on }
        _ = await updater().dailyCheck()
        let file = context.paths.state.appendingPathComponent("update-check.json")
        #expect(FSScan.exists(file))
        let cached = try #require(updater().cachedStatus())
        #expect(cached.release.version == "1.5.0")
        #expect(cached.release.asset(UpdateAssets.checksums) != nil)
        #expect(cached.checkedAt == clock.date)
    }

    @Test func newerIsJudgedAgainstTheVersionThatAsks() async {
        context.settings.update { $0.updateCheck = .on }
        _ = await updater(current: "1.4.2").dailyCheck()
        // After the update the same remembered answer is no longer news.
        let after = await updater(current: "1.5.0").dailyCheck()
        #expect(!after.fetched)
        #expect(after.status?.isNewer == false)
        #expect(fetches == 1)
    }

    @Test func staysQuietWhenOffline() async {
        context.settings.update { $0.updateCheck = .on }
        _ = await updater().dailyCheck()
        clock.advance(hours: 30)
        github.setOffline(true)
        let result = await updater().dailyCheck()
        #expect(!result.fetched)
        #expect(result.status?.release.version == "1.5.0", "what was known before is still known")
        #expect(result.problem != nil)
        #expect(result.problem?.wantsToken == false)
        // The failed try is not written down as a check: the next one asks again.
        github.setOffline(false)
        #expect(await updater().dailyCheck().fetched)
    }

    @Test func aMissingTokenIsReportedButNotThrown() async {
        context.settings.update { $0.updateCheck = .on }
        let empty = FakeGitHub()
        let updater = Updater(context: context, parts: UpdateParts(transport: empty, currentVersion: "1.4.2"))
        let result = await updater.dailyCheck()
        #expect(result.status == nil)
        #expect(result.problem == .needsToken)

        // GitHub has answered: that was the check of the day, and it still says why.
        clock.advance(hours: 12)
        let again = await updater.dailyCheck()
        #expect(again.problem == .needsToken)
        #expect(empty.count(SignedRelease.latest) == 1)
        clock.advance(hours: 12.1)
        _ = await updater.dailyCheck()
        #expect(empty.count(SignedRelease.latest) == 2)
    }

    @Test func aRefusalKeepsWhatWasFoundBefore() async {
        context.settings.update { $0.updateCheck = .on }
        _ = await updater().dailyCheck()
        clock.advance(hours: 25)
        github.serve(SignedRelease.latest, status: 401)
        for _ in 0..<2 {
            let result = await updater().dailyCheck()
            #expect(result.problem == .tokenRefused)
            #expect(result.status?.release.version == "1.5.0")
        }
        #expect(fetches == 2)
    }

    @Test func aNewTokenIsTriedAtOnce() async throws {
        context.settings.update { $0.updateCheck = .on }
        github.serve(SignedRelease.latest, status: 401)
        #expect(await updater().dailyCheck().problem == .tokenRefused)
        try release.publish(on: github)
        let updater = updater()
        try updater.storeToken("ghp_new")
        #expect(await updater.dailyCheck().fetched)
    }

    @Test func aCheckTheUserAsksForAlwaysFetches() async throws {
        // Even with the daily check off, and even right after another check.
        context.settings.update { $0.updateCheck = .off }
        let first = try await updater().checkNow()
        let second = try await updater().checkNow()
        #expect(first.release.version == "1.5.0")
        #expect(second.isNewer)
        #expect(fetches == 2)
        github.setOffline(true)
        await #expect(throws: UpdateError.self) { try await updater().checkNow() }
    }

    @Test func aClockSetBackDoesNotFreezeTheCheck() async {
        context.settings.update { $0.updateCheck = .on }
        _ = await updater().dailyCheck()
        clock.advance(hours: -48)
        #expect(await updater().dailyCheck().fetched, "a remembered check from the future is not trusted")
    }

    @Test func theDemoNeverFetchesOrWrites() async throws {
        let demo = AppContext.demo()
        demo.settings.update { $0.updateCheck = .on }
        let updater = Updater(context: demo, parts: UpdateParts(transport: github, currentVersion: "1.4.2"))
        let daily = await updater.dailyCheck()
        #expect(daily.status == nil)
        #expect(!daily.fetched)
        let asked = try await updater.checkNow()
        #expect(asked.release == Release.demo(now: asked.checkedAt))
        #expect(updater.cachedStatus() == nil)
        #expect(github.asked.isEmpty)
        await #expect(throws: UpdateError.demo) { try await updater.install(asked.release) }
        #expect(throws: UpdateError.demo) { try updater.relaunch() }
    }
}
