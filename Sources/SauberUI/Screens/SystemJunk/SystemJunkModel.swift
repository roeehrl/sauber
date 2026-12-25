import Observation
import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real SystemJunk model. `SystemJunkModel(context:)`, `scan()`,
// `loadDemo()` and the `CleaningSectionModel` members are the contract the Overview relies on.

@Observable
public final class SystemJunkModel: CleaningSectionModel {
    public let section = SectionID.systemJunk
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: SystemJunkReport?

    public init(context: AppContext) {
        self.context = context
    }

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? { phase == .ready && totals.foundBytes > 0 ? ByteFormat.string(totals.foundBytes, units: context.settings.value.units) : nil }

    public func scan() async {
        phase = .scanning("")
        report = await SystemJunkScanner(context: context).scan()
        phase = .ready
    }

    public func loadDemo() {
        report = .demo()
        phase = .ready
    }

    // Cleaning. The placeholder selects all or nothing.
    public private(set) var allSelected = true
    public var selectedBytes: Int64 { allSelected ? (totals.safeBytes > 0 ? totals.safeBytes : totals.foundBytes) : 0 }
    public var selectedItems: Int { allSelected ? totals.items : 0 }
    public var selectionState: CheckState {
        guard allSelected else { return .off }
        return selectedBytes < totals.foundBytes ? .mixed : .on
    }
    public func setAllSelected(_ on: Bool) { allSelected = on }
    public func cleanSelected(dryRun: Bool) async -> CleanSummary { .nothing }
}
