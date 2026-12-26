import Foundation

/// A report whose findings can be cleaned in one go.
public protocol CleanableReport: SectionReport {
    /// One request for everything that is selected without the user asking.
    func defaultCleanRequests() -> [CleanRequest]
}
