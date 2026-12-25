import Foundation

// PLACEHOLDER: replaced by the real Duplicates implementation. The type names, `demo()` and
// `DuplicatesScanner.scan(progress:)` are the contract the rest of the app relies on.

/// What a scan of this section found.
public struct DuplicatesReport: SectionReport {
    public static let section = SectionID.duplicates
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
    }

    /// The figures in the mockups.
    public static func demo() -> DuplicatesReport {
        DuplicatesReport(
            totals: SectionTotals(foundBytes: 3100000000, safeBytes: 0, reviewBytes: 3100000000, items: 125),
            headline: "125 copies in 87 sets",
            attention: nil)
    }
}

public struct DuplicatesScanner: Sendable {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DuplicatesReport {
        context.isDemo ? .demo() : DuplicatesReport()
    }
}
