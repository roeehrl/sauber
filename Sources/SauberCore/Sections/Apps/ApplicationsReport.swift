import Foundation

// PLACEHOLDER: replaced by the real Applications implementation. The type names, `demo()` and
// `ApplicationsScanner.scan(progress:)` are the contract the rest of the app relies on.

/// What a scan of this section found.
public struct ApplicationsReport: SectionReport {
    public static let section = SectionID.applications
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
    }

    /// The figures in the mockups.
    public static func demo() -> ApplicationsReport {
        ApplicationsReport(
            totals: SectionTotals(foundBytes: 96200000000, safeBytes: 0, reviewBytes: 6200000000, items: 64),
            headline: "6 updates · 2 not opened in 6 months",
            attention: Attention("6 updates", tone: .neutral))
    }
}

public struct ApplicationsScanner: Sendable {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> ApplicationsReport {
        context.isDemo ? .demo() : ApplicationsReport()
    }
}
