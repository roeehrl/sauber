import Observation
import SauberCore
import SwiftUI

/// Where a section is with its scan.
public enum SectionPhase: Sendable, Equatable {
    /// Not scanned yet.
    case idle
    /// Scanning; the text says what it is looking at right now.
    case scanning(String)
    /// Scanned: the section has something to show.
    case ready
    case failed(String)

    public var isScanning: Bool {
        if case .scanning = self { return true }
        return false
    }
}

/// What the Overview and the sidebar need from the model behind each section.
public protocol SectionModel: AnyObject, Sendable {
    var section: SectionID { get }
    var phase: SectionPhase { get }
    var totals: SectionTotals { get }
    /// One line for the Overview: "14 items run without asking".
    var headline: String { get }
    var attention: Attention? { get }
    /// The small figure beside the section in the sidebar, or nil.
    var sidebarBadge: String? { get }
    /// Looks at the disk. Changes nothing.
    func scan() async
    /// Fills the section with the sample data.
    func loadDemo()
    /// The section is removing or changing something right now, so an update has to wait.
    var isWorking: Bool { get }
}

public extension SectionModel {
    var isWorking: Bool { false }
}

/// A section whose findings can be removed.
public protocol CleaningSectionModel: SectionModel {
    /// The size of what is selected right now.
    var selectedBytes: Int64 { get }
    var selectedItems: Int { get }
    /// On when everything found is selected, off when nothing is, mixed in between.
    var selectionState: CheckState { get }
    /// On: back to what Sauber selects for you. Off: nothing selected.
    func setAllSelected(_ on: Bool)
    /// Removes what is selected. With `dryRun` nothing is changed.
    func cleanSelected(dryRun: Bool) async -> CleanSummary
}

/// The tabs of the Settings window.
public enum SettingsTab: String, Sendable, CaseIterable, Identifiable {
    case general, scanning, developer, schedule, menuBar, exclusions, updates, agents

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: L("General")
        case .scanning: L("Scanning")
        case .developer: L("Developer")
        case .schedule: L("Schedule")
        case .menuBar: L("Menu Bar")
        case .exclusions: L("Exclusions")
        case .updates: L("Updates")
        case .agents: L("Agents")
        }
    }

    public var icon: Icon {
        switch self {
        case .general: .gear
        case .scanning: .search
        case .developer: .code
        case .schedule: .calendar
        case .menuBar: .screen
        case .exclusions: .filter
        case .updates: .download
        case .agents: .terminal
        }
    }
}

/// The settings, observable, saved as they change.
@Observable
public final class SettingsModel {
    private let store: SettingsStore

    public var value: SauberSettings {
        didSet {
            guard value != oldValue else { return }
            let v = value
            store.update { $0 = v }
        }
    }

    public init(store: SettingsStore) {
        self.store = store
        self.value = store.value
    }
}
