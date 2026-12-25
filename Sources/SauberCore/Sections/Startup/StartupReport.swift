import Foundation

// PLACEHOLDER: replaced by the real Startup implementation. The type names, `demo()` and
// `StartupScanner.scan(progress:)` are the contract the rest of the app relies on.

/// What a scan of this section found.
public struct StartupReport: SectionReport {
    public static let section = SectionID.startup
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
    }

    /// The figures in the mockups.
    public static func demo() -> StartupReport {
        StartupReport(
            totals: SectionTotals(foundBytes: 0, safeBytes: 0, reviewBytes: 0, items: 14),
            headline: "14 items run without asking",
            attention: Attention("2 new", tone: .amber))
    }
}

public struct StartupScanner: Sendable {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> StartupReport {
        context.isDemo ? .demo() : StartupReport()
    }
}
