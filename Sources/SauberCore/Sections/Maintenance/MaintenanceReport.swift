import Foundation

// PLACEHOLDER: replaced by the real Maintenance implementation. The type names, `demo()` and
// `MaintenanceScanner.scan(progress:)` are the contract the rest of the app relies on.

/// What a scan of this section found.
public struct MaintenanceReport: SectionReport {
    public static let section = SectionID.maintenance
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
    }

    /// The figures in the mockups.
    public static func demo() -> MaintenanceReport {
        MaintenanceReport(
            totals: SectionTotals(foundBytes: 0, safeBytes: 0, reviewBytes: 0, items: 6),
            headline: "6 tasks",
            attention: nil)
    }
}

public struct MaintenanceScanner: Sendable {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> MaintenanceReport {
        context.isDemo ? .demo() : MaintenanceReport()
    }
}
