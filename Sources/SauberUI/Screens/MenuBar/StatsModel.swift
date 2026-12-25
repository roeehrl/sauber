import Observation
import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real live-figures model.

/// Live figures for the menu bar.
@Observable
public final class StatsModel {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    public func loadDemo() {}
}
