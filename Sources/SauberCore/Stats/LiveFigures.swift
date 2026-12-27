import Foundation

/// One look at the system's counters, with the moment it was taken.
public struct StatsReading: Sendable, Equatable {
    /// Seconds on a clock that only runs forwards.
    public var time: TimeInterval
    public var cpu: CPUTicks?
    public var memory: MemoryUsage?
    public var network: NetworkCounters?

    public init(time: TimeInterval, cpu: CPUTicks?, memory: MemoryUsage?, network: NetworkCounters?) {
        self.time = time
        self.cpu = cpu
        self.memory = memory
        self.network = network
    }

    /// Reads the counters of this Mac. Three short calls into the system: cheap enough to
    /// make once a second.
    public static func now() -> StatsReading {
        StatsReading(
            time: ProcessInfo.processInfo.systemUptime, cpu: CPUTicks.read(), memory: MemoryUsage.read(),
            network: NetworkCounters.read())
    }
}

/// The three figures the menu bar shows. A figure is nil while it is not known: before the
/// second reading for the processor and the network, or when the system will not say.
public struct LiveFigures: Sendable, Equatable {
    public var processor: CPUUsage?
    public var memory: MemoryUsage?
    public var network: NetworkRate?
    /// The busiest the network has been lately, in bytes per second. The network bar is
    /// drawn against it.
    public var networkPeak: Double

    public init(processor: CPUUsage? = nil, memory: MemoryUsage? = nil, network: NetworkRate? = nil, networkPeak: Double = 0) {
        self.processor = processor
        self.memory = memory
        self.network = network
        self.networkPeak = networkPeak
    }

    /// Nothing known yet.
    public static let waiting = LiveFigures()

    /// The sample figures: 12% busy, 11 GB of 16 GB, 2.4 MB/s down and 0.3 up.
    public static let demo = LiveFigures(
        processor: CPUUsage(user: 0.08, system: 0.04, idle: 0.88),
        memory: MemoryUsage(usedBytes: 11 * StatsFormat.memoryGigabyte, totalBytes: 16 * StatsFormat.memoryGigabyte),
        network: NetworkRate(downBytesPerSecond: 2_400_000, upBytesPerSecond: 300_000),
        networkPeak: 8_000_000)

    /// A quiet network still gets a bar with some room in it: the bar's full width is never
    /// less than this many bytes per second.
    public static let smallestNetworkScale: Double = 1_000_000

    /// How full the network bar is, 0 to 1: the download rate against the recent peak.
    public var networkFraction: Double {
        guard let network else { return 0 }
        let scale = max(networkPeak, Self.smallestNetworkScale)
        return min(max(network.downBytesPerSecond / scale, 0), 1)
    }

    /// The figures between two readings. With no earlier reading only memory is known.
    public static func between(_ earlier: StatsReading?, _ later: StatsReading, peak: Double = 0) -> LiveFigures {
        var figures = LiveFigures(memory: later.memory, networkPeak: peak)
        guard let earlier else { return figures }
        if let now = later.cpu, let before = earlier.cpu {
            figures.processor = now.usage(since: before)
        }
        if let now = later.network, let before = earlier.network {
            figures.network = now.rate(since: before, seconds: later.time - earlier.time)
        }
        if let network = figures.network {
            figures.networkPeak = max(peak, network.downBytesPerSecond, network.upBytesPerSecond)
        }
        return figures
    }
}

/// Turns readings into figures by remembering the reading before. One call a second is
/// what it is meant for.
public actor StatsSampler {
    private let read: @Sendable () -> StatsReading
    private var last: StatsReading?
    private var peak: Double = 0

    /// How much of the remembered peak is kept from one sample to the next, so the network
    /// bar finds its scale again a minute or so after a burst.
    static let peakDecay = 0.97

    /// `read` is where the counters come from. Tests hand in their own.
    public init(read: @escaping @Sendable () -> StatsReading = { StatsReading.now() }) {
        self.read = read
    }

    /// Reads the counters and compares them with the last reading.
    public func sample() -> LiveFigures {
        let reading = read()
        let figures = LiveFigures.between(last, reading, peak: peak * Self.peakDecay)
        peak = figures.networkPeak
        last = reading
        return figures
    }

    /// Forgets the last reading. Call it after a pause, so the next figures are about the
    /// last second and not about the whole pause.
    public func reset() {
        last = nil
    }
}

/// The figures as the menu bar writes them.
public enum StatsFormat {
    /// Memory is counted in steps of 1024, as it is sold: a Mac with "64 GB" has 64 of these.
    public static let memoryGigabyte: Int64 = 1 << 30

    /// What stands in for a figure that is not known.
    public static let unknown = "–"

    /// "12%"
    public static func percent(_ usage: CPUUsage?) -> String {
        guard let usage else { return unknown }
        return "\(busyPercent(usage))%"
    }

    /// "88% idle". Rounded so that it adds up to 100 with `percent`.
    public static func idle(_ usage: CPUUsage?) -> String {
        guard let usage else { return L("measuring") }
        return L("\(100 - busyPercent(usage))% idle")
    }

    private static func busyPercent(_ usage: CPUUsage) -> Int {
        min(max(Int((usage.busy * 100).rounded()), 0), 100)
    }

    /// "39 GB", or "7.4 GB" below ten.
    public static func memoryUsed(_ memory: MemoryUsage?) -> String {
        guard let memory else { return unknown }
        let gb = Double(max(memory.usedBytes, 0)) / Double(memoryGigabyte)
        return ByteFormat.number(gb, decimals: gb < 9.95 ? 1 : 0) + " " + ByteFormat.unit(.gb)
    }

    /// "of 64 GB"
    public static func memoryInstalled(_ memory: MemoryUsage?) -> String {
        guard let memory else { return L("not known") }
        let gb = Double(max(memory.totalBytes, 0)) / Double(memoryGigabyte)
        let whole = abs(gb - gb.rounded()) < 0.05
        return L("of \(ByteFormat.number(gb, decimals: whole ? 0 : 1)) GB")
    }

    /// A rate as a number and its unit: ("2.4", "MB/s"). Counted in steps of 1000, as
    /// network speeds are.
    public static func rate(_ bytesPerSecond: Double) -> (value: String, unit: String) {
        let b = max(bytesPerSecond, 0)
        let kb = b / 1000, mb = kb / 1000, gb = mb / 1000
        if gb >= 0.99995 { return (ByteFormat.number(gb, decimals: 1), "GB/s") }
        if kb >= 999.5 { return (ByteFormat.number(mb, decimals: 1), "MB/s") }
        return (ByteFormat.number(kb, decimals: 0), "KB/s")
    }

    /// The download rate: "2.4 MB/s".
    public static func networkValue(_ network: NetworkRate?) -> String {
        guard let network else { return unknown }
        let down = rate(network.downBytesPerSecond)
        return "\(down.value) \(down.unit)"
    }

    /// What goes under the download rate: "down, 0.3 up". The upload is written in the
    /// download's unit when that says something, and with its own unit when it does not.
    public static func networkDetail(_ network: NetworkRate?) -> String {
        guard let network else { return L("measuring") }
        let down = rate(network.downBytesPerSecond), up = rate(network.upBytesPerSecond)
        if down.unit == up.unit { return L("down, \(up.value) up") }
        if down.unit == "MB/s", network.upBytesPerSecond >= 50_000 {
            return L("down, \(ByteFormat.number(network.upBytesPerSecond / 1_000_000, decimals: 1)) up")
        }
        return L("down, \(up.value) \(up.unit) up")
    }
}
