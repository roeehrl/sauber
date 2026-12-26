import Darwin
import Foundation

/// Bytes received and sent, per network interface, since each one came up. The system
/// keeps these as 32-bit counters, so a busy interface starts again from zero every 4 GB.
public struct NetworkCounters: Sendable, Equatable {
    public struct Interface: Sendable, Equatable {
        public var received: UInt32
        public var sent: UInt32

        public init(received: UInt32, sent: UInt32) {
            self.received = received
            self.sent = sent
        }
    }

    /// By interface name: "en0".
    public var interfaces: [String: Interface]

    public init(interfaces: [String: Interface] = [:]) {
        self.interfaces = interfaces
    }

    /// A jump bigger than this between two readings is taken for an interface that went
    /// down and came back with its counters at zero, not for traffic.
    static let largestBelievableStep: UInt32 = 1 << 31

    /// Whether an interface's traffic is counted. Loopback is traffic that never leaves the
    /// Mac. Tunnels, bridges and Apple's device-to-device links carry bytes that a real
    /// interface carries too, so counting them would count the same traffic twice. What is
    /// left is Ethernet and Wi-Fi ("en…") and a cellular modem ("pdp_ip…").
    public static func counts(name: String, flags: Int32) -> Bool {
        guard flags & IFF_LOOPBACK == 0, flags & IFF_UP != 0 else { return false }
        return name.hasPrefix("en") || name.hasPrefix("pdp_ip")
    }

    /// Bytes per second between an earlier reading and this one. An interface that is in
    /// only one of the two readings is left out. Nil when no time has passed.
    public func rate(since earlier: NetworkCounters, seconds: Double) -> NetworkRate? {
        guard seconds > 0 else { return nil }
        var received: Double = 0, sent: Double = 0
        for (name, now) in interfaces {
            guard let before = earlier.interfaces[name] else { continue }
            received += Double(Self.step(from: before.received, to: now.received))
            sent += Double(Self.step(from: before.sent, to: now.sent))
        }
        return NetworkRate(downBytesPerSecond: received / seconds, upBytesPerSecond: sent / seconds)
    }

    /// How far a 32-bit counter moved, across a wrap if there was one.
    static func step(from before: UInt32, to now: UInt32) -> UInt32 {
        let moved = now &- before
        return moved > largestBelievableStep ? 0 : moved
    }

    /// The counters as they are now, or nil if the system will not say.
    public static func read() -> NetworkCounters? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return nil }
        defer { freeifaddrs(head) }
        var out: [String: Interface] = [:]
        var next = head
        while let entry = next {
            next = entry.pointee.ifa_next
            // Each interface is listed once per address. Only the link-level entry carries
            // the counters.
            guard let address = entry.pointee.ifa_addr, Int32(address.pointee.sa_family) == AF_LINK,
                  let data = entry.pointee.ifa_data, let cName = entry.pointee.ifa_name
            else { continue }
            let name = String(cString: cName)
            guard counts(name: name, flags: Int32(bitPattern: entry.pointee.ifa_flags)) else { continue }
            let counters = data.assumingMemoryBound(to: if_data.self).pointee
            out[name] = Interface(received: counters.ifi_ibytes, sent: counters.ifi_obytes)
        }
        return NetworkCounters(interfaces: out)
    }
}

/// Network traffic right now.
public struct NetworkRate: Sendable, Equatable {
    public var downBytesPerSecond: Double
    public var upBytesPerSecond: Double

    public init(downBytesPerSecond: Double, upBytesPerSecond: Double) {
        self.downBytesPerSecond = downBytesPerSecond
        self.upBytesPerSecond = upBytesPerSecond
    }
}
