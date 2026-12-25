import Darwin
import Foundation

/// The kernel's port for questions about this Mac. Asked for once: every call to
/// `mach_host_self()` hands out another reference.
let statsHostPort: mach_port_t = mach_host_self()

/// Processor time since start-up, added over all cores, in the kernel's ticks. The
/// counters are 32 bits wide and start again from zero when they are full, which takes
/// about a month on a Mac with many cores.
public struct CPUTicks: Sendable, Equatable {
    public var user: UInt32
    public var system: UInt32
    public var idle: UInt32
    public var nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32 = 0) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    /// How the processor spent its time between an earlier reading and this one. Nil when
    /// no time has passed between the two.
    public func usage(since earlier: CPUTicks) -> CPUUsage? {
        // Wrapping subtraction gives the right difference across a counter that started again.
        let user = Double(self.user &- earlier.user) + Double(self.nice &- earlier.nice)
        let system = Double(self.system &- earlier.system)
        let idle = Double(self.idle &- earlier.idle)
        let total = user + system + idle
        guard total > 0 else { return nil }
        return CPUUsage(user: user / total, system: system / total, idle: idle / total)
    }

    /// The counters as they are now, or nil if the system will not say.
    public static func read() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(statsHostPort, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        // The order is fixed by the kernel: user, system, idle, nice.
        return CPUTicks(
            user: info.cpu_ticks.0, system: info.cpu_ticks.1, idle: info.cpu_ticks.2, nice: info.cpu_ticks.3)
    }
}

/// Shares of processor time, each from 0 to 1. They add up to 1.
public struct CPUUsage: Sendable, Equatable {
    /// Time spent in apps, low-priority work included.
    public var user: Double
    /// Time spent in the system itself.
    public var system: Double
    public var idle: Double

    public init(user: Double, system: Double, idle: Double) {
        self.user = user
        self.system = system
        self.idle = idle
    }

    /// Everything that is not idle.
    public var busy: Double { min(max(user + system, 0), 1) }
}
