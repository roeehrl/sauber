import Foundation

/// The sections of the app, in sidebar order.
public enum SectionID: String, Codable, Sendable, CaseIterable, Identifiable {
    case overview
    case systemJunk
    case developer
    case largeFiles
    case duplicates
    case applications
    case startup
    case maintenance
    case diskMap
    case protection

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: L("Overview")
        case .systemJunk: L("System Junk")
        case .developer: L("Developer")
        case .largeFiles: L("Large & Old Files")
        case .duplicates: L("Duplicates")
        case .applications: L("Applications")
        case .startup: L("Startup Items")
        case .maintenance: L("Maintenance")
        case .diskMap: L("Disk Map")
        case .protection: L("Protection")
        }
    }
}

/// What Sauber thinks of a piece of disk space. The same three states colour the tile map,
/// the Disk Map and every list.
public enum SafetyState: String, Codable, Sendable, CaseIterable {
    /// Leave it. Sauber never offers to remove it.
    case keep
    /// Worth a look: it can go, but only you can tell whether it should.
    case review
    /// Safe to clear: an app, a build or a download recreates it.
    case safe
}

/// A section's sizes, as the Overview and the command line need them.
public struct SectionTotals: Sendable, Codable, Equatable {
    /// Everything the section found.
    public var foundBytes: Int64
    /// The part that is safe to clear and selected for you.
    public var safeBytes: Int64
    /// The part that is worth a look and left unselected.
    public var reviewBytes: Int64
    /// How many things the section found (files, apps, items: whatever it lists).
    public var items: Int

    public init(foundBytes: Int64 = 0, safeBytes: Int64 = 0, reviewBytes: Int64 = 0, items: Int = 0) {
        self.foundBytes = foundBytes
        self.safeBytes = safeBytes
        self.reviewBytes = reviewBytes
        self.items = items
    }

    public static let zero = SectionTotals()
}

/// A short flag beside a section: "2 new", "Clear", "6 updates".
public struct Attention: Sendable, Codable, Equatable {
    public enum Tone: String, Codable, Sendable { case neutral, accent, amber, red }
    public var text: String
    public var tone: Tone

    public init(_ text: String, tone: Tone = .neutral) {
        self.text = text
        self.tone = tone
    }
}

/// What every section's scan result can say about itself.
public protocol SectionReport: Sendable, Codable {
    static var section: SectionID { get }
    var totals: SectionTotals { get }
    /// One line for the Overview and the command line: "14 items run without asking".
    var headline: String { get }
    /// A flag for the Overview row and the sidebar, if something wants attention.
    var attention: Attention? { get }
}
