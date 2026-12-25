import Foundation

// PLACEHOLDER: replaced by the real LargeFiles implementation. The type names, `demo()` and
// `LargeFilesScanner.scan(progress:)` are the contract the rest of the app relies on.

/// What a scan of this section found.
public struct LargeFilesReport: SectionReport {
    public static let section = SectionID.largeFiles
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
    }

    /// The figures in the mockups.
    public static func demo() -> LargeFilesReport {
        LargeFilesReport(
            totals: SectionTotals(foundBytes: 22400000000, safeBytes: 0, reviewBytes: 22400000000, items: 41),
            headline: "41 files over 1 GB, unopened for a year or more",
            attention: nil)
    }
}

public struct LargeFilesScanner: Sendable {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> LargeFilesReport {
        context.isDemo ? .demo() : LargeFilesReport()
    }
}
