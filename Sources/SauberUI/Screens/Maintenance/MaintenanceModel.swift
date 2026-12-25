import Observation
import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real Maintenance model. `MaintenanceModel(context:)`, `scan()`,
// `loadDemo()` and the `SectionModel` members are the contract the Overview relies on.

@Observable
public final class MaintenanceModel: SectionModel {
    public let section = SectionID.maintenance
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: MaintenanceReport?

    public init(context: AppContext) {
        self.context = context
    }

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? { nil }

    public func scan() async {
        phase = .scanning("")
        report = await MaintenanceScanner(context: context).scan()
        phase = .ready
    }

    public func loadDemo() {
        report = .demo()
        phase = .ready
    }
}
