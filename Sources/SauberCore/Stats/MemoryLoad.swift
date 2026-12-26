import Darwin
import Foundation

/// The kernel's count of memory pages, by what they are used for.
public struct MemoryPages: Sendable, Equatable {
    /// Pages that hold apps' own data (not files read from disk).
    public var appPages: UInt64
    /// The part of `appPages` the system may throw away when it needs room.
    public var purgeablePages: UInt64
    /// Pages the system has pinned in memory.
    public var wiredPages: UInt64
    /// Pages taken up by compressed memory.
    public var compressedPages: UInt64
    /// Bytes in one page.
    public var pageSize: UInt64

    public init(appPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64, compressedPages: UInt64, pageSize: UInt64) {
        self.appPages = appPages
        self.purgeablePages = purgeablePages
        self.wiredPages = wiredPages
        self.compressedPages = compressedPages
        self.pageSize = pageSize
    }

    /// Memory in use as Activity Monitor counts it: app memory, wired memory and compressed
    /// memory. Files the system keeps in memory to be quick are not counted: that memory is
    /// given back the moment an app asks for it.
    public var usedBytes: Int64 {
        let app = appPages > purgeablePages ? appPages - purgeablePages : 0
        let pages = app + wiredPages + compressedPages
        let (bytes, overflow) = pages.multipliedReportingOverflow(by: pageSize)
        return overflow ? Int64.max : Int64(clamping: bytes)
    }

    /// The counts as they are now, or nil if the system will not say.
    public static func read() -> MemoryPages? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(statsHostPort, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(statsHostPort, &pageSize) == KERN_SUCCESS, pageSize > 0 else { return nil }
        return MemoryPages(
            appPages: UInt64(info.internal_page_count), purgeablePages: UInt64(info.purgeable_count),
            wiredPages: UInt64(info.wire_count), compressedPages: UInt64(info.compressor_page_count),
            pageSize: UInt64(pageSize))
    }
}

/// Memory in use and memory installed.
public struct MemoryUsage: Sendable, Equatable {
    public var usedBytes: Int64
    public var totalBytes: Int64

    public init(usedBytes: Int64, totalBytes: Int64) {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
    }

    /// The share in use, 0 to 1.
    public var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }

    /// Memory installed in this Mac (`hw.memsize`), or nil if the system will not say.
    public static func installedBytes() -> Int64? {
        var size: UInt64 = 0
        var length = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.memsize", &size, &length, nil, 0) == 0, size > 0 else { return nil }
        return Int64(clamping: size)
    }

    /// What is in use right now, or nil if either figure is missing.
    public static func read() -> MemoryUsage? {
        guard let pages = MemoryPages.read(), let total = installedBytes() else { return nil }
        return MemoryUsage(usedBytes: min(pages.usedBytes, total), totalBytes: total)
    }
}
