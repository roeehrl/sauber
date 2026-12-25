import Foundation

// PLACEHOLDER: replaced by the real Protection implementation. The type names, `demo()` and
// `ProtectionScanner.scan(progress:)` are the contract the rest of the app relies on.

/// What a scan of this section found.
public struct ProtectionReport: SectionReport {
    public static let section = SectionID.protection
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
    }

    /// The figures in the mockups.
    public static func demo() -> ProtectionReport {
        ProtectionReport(
            totals: SectionTotals(foundBytes: 0, safeBytes: 0, reviewBytes: 0, items: 64),
            headline: "No known malware in 64 apps",
            attention: Attention("Clear", tone: .accent))
    }
}

public struct ProtectionScanner: Sendable {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> ProtectionReport {
        context.isDemo ? .demo() : ProtectionReport()
    }
}
