import Darwin
import Foundation
import Testing
@testable import SauberCore

@Suite struct ProcessorLoadTests {
    @Test func usageIsTheShareOfTicksBetweenTwoReadings() throws {
        let before = CPUTicks(user: 1_000, system: 500, idle: 8_000, nice: 0)
        let after = CPUTicks(user: 1_080, system: 540, idle: 8_880, nice: 0)
        let usage = try #require(after.usage(since: before))
        #expect(abs(usage.user - 0.08) < 1e-9)
        #expect(abs(usage.system - 0.04) < 1e-9)
        #expect(abs(usage.idle - 0.88) < 1e-9)
        #expect(abs(usage.busy - 0.12) < 1e-9)
    }

    @Test func lowPriorityWorkCountsAsUserTime() throws {
        let before = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)
        let after = CPUTicks(user: 10, system: 10, idle: 60, nice: 20)
        let usage = try #require(after.usage(since: before))
        #expect(abs(usage.user - 0.3) < 1e-9)
        #expect(abs(usage.busy - 0.4) < 1e-9)
    }

    @Test func aCounterThatStartedAgainStillGivesTheRightDifference() throws {
        // The idle counter passed its 32-bit limit between the two readings.
        let before = CPUTicks(user: 100, system: 100, idle: UInt32.max - 49, nice: 0)
        let after = CPUTicks(user: 125, system: 125, idle: 100, nice: 0)
        let usage = try #require(after.usage(since: before))
        // 25 + 25 busy ticks, 150 idle ticks.
        #expect(abs(usage.busy - 0.25) < 1e-9)
        #expect(abs(usage.idle - 0.75) < 1e-9)
    }

    @Test func noTimePassedGivesNoFigure() {
        let ticks = CPUTicks(user: 5, system: 5, idle: 5, nice: 5)
        #expect(ticks.usage(since: ticks) == nil)
    }

    @Test func thisMacAnswers() throws {
        let ticks = try #require(CPUTicks.read())
        #expect(UInt64(ticks.user) + UInt64(ticks.system) + UInt64(ticks.idle) > 0)
    }
}

@Suite struct MemoryLoadTests {
    @Test func usedIsAppMemoryPlusWiredPlusCompressed() {
        let pages = MemoryPages(
            appPages: 1_000, purgeablePages: 100, wiredPages: 300, compressedPages: 200, pageSize: 16_384)
        #expect(pages.usedBytes == Int64(1_400) * 16_384)
    }

    @Test func purgeableMemoryNeverMakesTheFigureNegative() {
        let pages = MemoryPages(appPages: 10, purgeablePages: 50, wiredPages: 5, compressedPages: 0, pageSize: 4_096)
        #expect(pages.usedBytes == 5 * 4_096)
    }

    @Test func fractionStaysBetweenZeroAndOne() {
        #expect(MemoryUsage(usedBytes: 39, totalBytes: 64).fraction == 39.0 / 64.0)
        #expect(MemoryUsage(usedBytes: 80, totalBytes: 64).fraction == 1)
        #expect(MemoryUsage(usedBytes: 1, totalBytes: 0).fraction == 0)
    }

    @Test func thisMacAnswers() throws {
        let memory = try #require(MemoryUsage.read())
        #expect(memory.totalBytes > 0)
        #expect(memory.usedBytes > 0)
        #expect(memory.usedBytes <= memory.totalBytes)
        #expect(MemoryUsage.installedBytes() == Int64(clamping: ProcessInfo.processInfo.physicalMemory))
    }
}

@Suite struct NetworkLoadTests {
    private func counters(_ pairs: [String: (UInt32, UInt32)]) -> NetworkCounters {
        NetworkCounters(interfaces: pairs.mapValues { .init(received: $0.0, sent: $0.1) })
    }

    @Test func rateIsBytesMovedDividedBySeconds() throws {
        let before = counters(["en0": (1_000_000, 500_000)])
        let after = counters(["en0": (5_800_000, 1_100_000)])
        let rate = try #require(after.rate(since: before, seconds: 2))
        #expect(rate.downBytesPerSecond == 2_400_000)
        #expect(rate.upBytesPerSecond == 300_000)
    }

    @Test func interfacesAreAddedUp() throws {
        let before = counters(["en0": (0, 0), "en5": (100, 100)])
        let after = counters(["en0": (1_000, 200), "en5": (600, 400)])
        let rate = try #require(after.rate(since: before, seconds: 1))
        #expect(rate.downBytesPerSecond == 1_500)
        #expect(rate.upBytesPerSecond == 500)
    }

    @Test func aCounterThatStartedAgainStillGivesTheRightDifference() throws {
        let before = counters(["en0": (UInt32.max - 999, 10)])
        let after = counters(["en0": (2_000, 10)])
        let rate = try #require(after.rate(since: before, seconds: 1))
        // 1,000 bytes up to the limit and 2,000 after it.
        #expect(rate.downBytesPerSecond == 3_000)
        #expect(rate.upBytesPerSecond == 0)
    }

    @Test func anInterfaceThatCameBackWithFreshCountersIsNotTraffic() throws {
        // The counter fell from 500 MB to almost nothing: the interface was restarted.
        let before = counters(["en0": (500_000_000, 500_000_000)])
        let after = counters(["en0": (4_000, 1_000)])
        let rate = try #require(after.rate(since: before, seconds: 1))
        #expect(rate.downBytesPerSecond == 0)
        #expect(rate.upBytesPerSecond == 0)
    }

    @Test func anInterfaceSeenOnlyOnceIsLeftOut() throws {
        let before = counters(["en0": (100, 100)])
        let after = counters(["en0": (300, 100), "en7": (9_000_000, 9_000_000)])
        let rate = try #require(after.rate(since: before, seconds: 1))
        #expect(rate.downBytesPerSecond == 200)
    }

    @Test func noTimePassedGivesNoFigure() {
        let c = counters(["en0": (1, 1)])
        #expect(c.rate(since: c, seconds: 0) == nil)
    }

    @Test func onlyRealInterfacesThatAreUpAreCounted() {
        let up = IFF_UP
        #expect(NetworkCounters.counts(name: "en0", flags: up))
        #expect(NetworkCounters.counts(name: "en12", flags: up | IFF_RUNNING))
        #expect(NetworkCounters.counts(name: "pdp_ip0", flags: up))
        // Loopback never leaves the Mac.
        #expect(!NetworkCounters.counts(name: "lo0", flags: up | IFF_LOOPBACK))
        #expect(!NetworkCounters.counts(name: "en0", flags: up | IFF_LOOPBACK))
        // Tunnels, bridges and device-to-device links repeat what a real interface carries.
        for name in ["utun3", "bridge0", "awdl0", "llw0", "ap1", "gif0", "stf0", "anpi0", "nan0"] {
            #expect(!NetworkCounters.counts(name: name, flags: up))
        }
        // An interface that is down carries nothing.
        #expect(!NetworkCounters.counts(name: "en0", flags: 0))
    }

    @Test func thisMacAnswersAndLeavesLoopbackOut() throws {
        let counters = try #require(NetworkCounters.read())
        #expect(counters.interfaces["lo0"] == nil)
        #expect(counters.interfaces.keys.allSatisfy { $0.hasPrefix("en") || $0.hasPrefix("pdp_ip") })
    }
}

@Suite struct LiveFiguresTests {
    private func reading(_ time: Double, busy: UInt32, idle: UInt32, received: UInt32, sent: UInt32) -> StatsReading {
        StatsReading(
            time: time, cpu: CPUTicks(user: busy, system: 0, idle: idle),
            memory: MemoryUsage(usedBytes: 39, totalBytes: 64),
            network: NetworkCounters(interfaces: ["en0": .init(received: received, sent: sent)]))
    }

    @Test func theFirstReadingOnlyKnowsMemory() {
        let figures = LiveFigures.between(nil, reading(10, busy: 5, idle: 5, received: 1, sent: 1))
        #expect(figures.processor == nil)
        #expect(figures.network == nil)
        #expect(figures.memory == MemoryUsage(usedBytes: 39, totalBytes: 64))
        #expect(figures.networkFraction == 0)
    }

    @Test func twoReadingsGiveAllThreeFigures() throws {
        let a = reading(10, busy: 0, idle: 0, received: 0, sent: 0)
        let b = reading(11, busy: 12, idle: 88, received: 2_400_000, sent: 300_000)
        let figures = LiveFigures.between(a, b)
        #expect(abs(try #require(figures.processor).busy - 0.12) < 1e-9)
        #expect(figures.network == NetworkRate(downBytesPerSecond: 2_400_000, upBytesPerSecond: 300_000))
        #expect(figures.networkPeak == 2_400_000)
        #expect(figures.networkFraction == 1)
    }

    @Test func theNetworkBarIsDrawnAgainstTheRecentPeak() {
        var figures = LiveFigures.demo
        #expect(abs(figures.networkFraction - 0.3) < 1e-9)
        // A quiet network does not fill the bar just because nothing was ever faster.
        figures.network = NetworkRate(downBytesPerSecond: 100_000, upBytesPerSecond: 0)
        figures.networkPeak = 100_000
        #expect(abs(figures.networkFraction - 0.1) < 1e-9)
    }

    @Test func aMissingCounterLeavesItsFigureUnknown() {
        var a = reading(1, busy: 0, idle: 0, received: 0, sent: 0)
        var b = reading(2, busy: 1, idle: 1, received: 10, sent: 10)
        a.network = nil
        b.cpu = nil
        let figures = LiveFigures.between(a, b)
        #expect(figures.processor == nil)
        #expect(figures.network == nil)
    }

    @Test func theSamplerComparesEachReadingWithTheOneBefore() async {
        let readings = MenuBarTestBox([
            reading(0, busy: 0, idle: 0, received: 0, sent: 0),
            reading(1, busy: 50, idle: 50, received: 1_000_000, sent: 0),
            reading(2, busy: 60, idle: 140, received: 1_500_000, sent: 0),
        ])
        let sampler = StatsSampler { readings.takeFirst() }

        let first = await sampler.sample()
        #expect(first.processor == nil)

        let second = await sampler.sample()
        #expect(second.processor?.busy == 0.5)
        #expect(second.network?.downBytesPerSecond == 1_000_000)
        #expect(second.networkPeak == 1_000_000)

        let third = await sampler.sample()
        #expect(third.processor?.busy == 0.1)
        #expect(third.network?.downBytesPerSecond == 500_000)
        // The peak fades slowly, so the bar keeps its scale for a while.
        #expect(third.networkPeak == 1_000_000 * StatsSampler.peakDecay)
    }

    @Test func afterAResetTheNextSampleStartsOver() async {
        let readings = MenuBarTestBox([
            reading(0, busy: 0, idle: 0, received: 0, sent: 0),
            reading(900, busy: 50, idle: 50, received: 9_000_000, sent: 0),
        ])
        let sampler = StatsSampler { readings.takeFirst() }
        _ = await sampler.sample()
        await sampler.reset()
        let afterPause = await sampler.sample()
        #expect(afterPause.processor == nil)
        #expect(afterPause.network == nil)
    }

    @Test func aRealSampleIsCheapAndPlausible() async {
        let sampler = StatsSampler()
        _ = await sampler.sample()
        try? await Task.sleep(for: .milliseconds(120))
        let figures = await sampler.sample()
        if let busy = figures.processor?.busy {
            #expect(busy >= 0 && busy <= 1)
        }
        if let network = figures.network {
            #expect(network.downBytesPerSecond >= 0 && network.upBytesPerSecond >= 0)
        }
        #expect(figures.memory != nil)
    }
}

@Suite struct StatsFormatTests {
    @Test func theSampleFiguresReadWell() {
        let f = LiveFigures.demo
        #expect(StatsFormat.percent(f.processor) == "12%")
        #expect(StatsFormat.idle(f.processor) == "88% idle")
        #expect(StatsFormat.memoryUsed(f.memory) == "11 GB")
        #expect(StatsFormat.memoryInstalled(f.memory) == "of 16 GB")
        #expect(StatsFormat.networkValue(f.network) == "2.4 MB/s")
        #expect(StatsFormat.networkDetail(f.network) == "down, 0.3 up")
        #expect(abs((f.memory?.fraction ?? 0) - 0.6875) < 0.001)
    }

    @Test func busyAndIdleAddUpToOneHundred() {
        let usage = CPUUsage(user: 0.33, system: 0.23, idle: 0.44)
        #expect(StatsFormat.percent(usage) == "56%")
        #expect(StatsFormat.idle(usage) == "44% idle")
    }

    @Test func unknownFiguresSaySo() {
        #expect(StatsFormat.percent(nil) == "–")
        #expect(StatsFormat.idle(nil) == "measuring")
        #expect(StatsFormat.memoryUsed(nil) == "–")
        #expect(StatsFormat.networkValue(nil) == "–")
        #expect(StatsFormat.networkDetail(nil) == "measuring")
    }

    @Test func memoryIsCountedAsItIsSold() {
        let gb = StatsFormat.memoryGigabyte
        #expect(StatsFormat.memoryUsed(MemoryUsage(usedBytes: 7 * gb + gb * 4 / 10, totalBytes: 16 * gb)) == "7.4 GB")
        #expect(StatsFormat.memoryInstalled(MemoryUsage(usedBytes: 0, totalBytes: 16 * gb)) == "of 16 GB")
        #expect(StatsFormat.memoryUsed(MemoryUsage(usedBytes: 12 * gb, totalBytes: 16 * gb)) == "12 GB")
    }

    @Test func ratesPickAUnitThatReads() {
        func rate(_ bytesPerSecond: Double) -> String {
            let r = StatsFormat.rate(bytesPerSecond)
            return "\(r.value) \(r.unit)"
        }
        #expect(rate(0) == "0 KB/s")
        #expect(rate(640) == "1 KB/s")
        #expect(rate(24_000) == "24 KB/s")
        #expect(rate(999_400) == "999 KB/s")
        #expect(rate(999_600) == "1.0 MB/s")
        #expect(rate(2_400_000) == "2.4 MB/s")
        #expect(rate(1_300_000_000) == "1.3 GB/s")
        #expect(rate(-5) == "0 KB/s")
    }

    @Test func theUploadIsWrittenSoThatItSaysSomething() {
        func detail(_ down: Double, _ up: Double) -> String {
            StatsFormat.networkDetail(NetworkRate(downBytesPerSecond: down, upBytesPerSecond: up))
        }
        #expect(detail(2_400_000, 1_100_000) == "down, 1.1 up")
        #expect(detail(2_400_000, 300_000) == "down, 0.3 up")
        // "0.0 up" would say nothing: a small upload keeps its own unit.
        #expect(detail(2_400_000, 20_000) == "down, 20 KB/s up")
        #expect(detail(24_000, 3_000) == "down, 3 up")
        #expect(detail(24_000, 2_400_000) == "down, 2.4 MB/s up")
    }
}

@Suite struct MenuBarTilesTests {
    @Test func aOneTerabyteDiskTakesFiveGigabytesATile() {
        #expect(MenuBarTiles.gigabytesPerTile(totalBytes: 994_700_000_000) == 5)
        #expect(MenuBarTiles.tiles(totalBytes: 994_700_000_000) == 199)
        #expect(MenuBarTiles.columns(totalBytes: 994_700_000_000) == 29)
    }

    @Test func smallAndLargeDisksStillFit() {
        let gb: Int64 = 1_000_000_000
        for total in [gb * 121, gb * 250, gb * 494, gb * 2_000, gb * 8_000, gb * 40_000] {
            let columns = MenuBarTiles.columns(totalBytes: total)
            #expect(columns >= 1 && columns <= MenuBarTiles.mostColumns)
            #expect(MenuBarTiles.steps.contains(MenuBarTiles.gigabytesPerTile(totalBytes: total)))
        }
        #expect(MenuBarTiles.gigabytesPerTile(totalBytes: gb * 250) == 1)
        #expect(MenuBarTiles.gigabytesPerTile(totalBytes: gb * 494) == 2)
        #expect(MenuBarTiles.gigabytesPerTile(totalBytes: gb * 2_000) == 10)
    }

    @Test func aDiskThatReportsNothingStillGetsATile() {
        #expect(MenuBarTiles.tiles(totalBytes: 0) == 1)
        #expect(MenuBarTiles.columns(totalBytes: -5) == 1)
    }
}
