import Observation
import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real Applications model. `ApplicationsModel(context:)`, `scan()`,
// `loadDemo()` and the `SectionModel` members are the contract the Overview relies on.

@Observable
public final class ApplicationsModel: SectionModel {
    public let section = SectionID.applications
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: ApplicationsReport?

    public init(context: AppContext) {
        self.context = context
    }

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? { attention?.text }

    public func scan() async {
        phase = .scanning("")
        report = await ApplicationsScanner(context: context).scan()
        phase = .ready
    }

    public func loadDemo() {
        report = .demo()
        phase = .ready
    }
}
