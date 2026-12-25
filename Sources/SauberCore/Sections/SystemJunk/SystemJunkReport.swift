import Foundation

// PLACEHOLDER: replaced by the real SystemJunk implementation. The type names, `demo()` and
// `SystemJunkScanner.scan(progress:)` are the contract the rest of the app relies on.

/// What a scan of this section found.
public struct SystemJunkReport: CleanableReport {
    public static let section = SectionID.systemJunk
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
    }

    public func defaultCleanRequests() -> [CleanRequest] { [] }

    /// The figures in the mockups.
    public static func demo() -> SystemJunkReport {
        SystemJunkReport(
            totals: SectionTotals(foundBytes: 18600000000, safeBytes: 18600000000, reviewBytes: 0, items: 2163),
            headline: "Logs, app caches, browser caches, updater leftovers",
            attention: nil)
    }
}

public struct SystemJunkScanner: Sendable {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> SystemJunkReport {
        context.isDemo ? .demo() : SystemJunkReport()
    }
}
