import Foundation

// PLACEHOLDER: replaced by the real Developer implementation. The type names, `demo()` and
// `DeveloperScanner.scan(progress:)` are the contract the rest of the app relies on.

/// What a scan of this section found.
public struct DeveloperReport: CleanableReport {
    public static let section = SectionID.developer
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
    public static func demo() -> DeveloperReport {
        DeveloperReport(
            totals: SectionTotals(foundBytes: 267800000000, safeBytes: 164700000000, reviewBytes: 103100000000, items: 961),
            headline: "Simulators, package caches, stale build folders",
            attention: nil)
    }
}

public struct DeveloperScanner: Sendable {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DeveloperReport {
        context.isDemo ? .demo() : DeveloperReport()
    }
}
