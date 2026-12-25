import Observation
import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real Protection model. `ProtectionModel(context:)`, `scan()`,
// `loadDemo()` and the `SectionModel` members are the contract the Overview relies on.

@Observable
public final class ProtectionModel: SectionModel {
    public let section = SectionID.protection
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: ProtectionReport?

    public init(context: AppContext) {
        self.context = context
    }

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? { nil }

    public func scan() async {
        phase = .scanning("")
        report = await ProtectionScanner(context: context).scan()
        phase = .ready
    }

    public func loadDemo() {
        report = .demo()
        phase = .ready
    }
}
