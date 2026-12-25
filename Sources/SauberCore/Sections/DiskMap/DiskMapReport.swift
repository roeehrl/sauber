import Foundation

// PLACEHOLDER: replaced by the real DiskMap implementation. The type names, `demo()` and
// `DiskMapScanner.scan(progress:)` are the contract the rest of the app relies on.

/// What a scan of this section found.
public struct DiskMapReport: SectionReport {
    public static let section = SectionID.diskMap
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
    }

    /// The figures in the mockups.
    public static func demo() -> DiskMapReport {
        DiskMapReport(
            totals: SectionTotals(foundBytes: 706800000000, safeBytes: 168100000000, reviewBytes: 100400000000, items: 14),
            headline: "706.8 GB in your home folder",
            attention: nil)
    }
}

public struct DiskMapScanner: Sendable {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DiskMapReport {
        context.isDemo ? .demo() : DiskMapReport()
    }
}
