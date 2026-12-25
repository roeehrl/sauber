import Observation
import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real update model. `notice`, `start()`, `answer(_:)` and
// `loadDemo(_:)` are the contract the shell and the screenshot harness rely on.

/// What the sidebar and the menu bar say about updates.
public enum UpdateNotice: Sendable, Equatable {
    case none
    /// The one-time question: may Sauber check GitHub daily?
    case ask
    case available(version: String)
}

@Observable
public final class UpdateModel {
    public let context: AppContext
    public private(set) var notice: UpdateNotice = .none

    public init(context: AppContext) {
        self.context = context
    }

    /// Called once at start-up: asks the question, or runs the daily check.
    public func start() async {}

    /// The answer to "Check GitHub daily for new versions?".
    public func answer(_ allow: Bool) {
        notice = .none
    }

    /// The states the mockups show.
    public enum DemoState: Sendable { case question, available, installing, updated }

    public func loadDemo(_ state: DemoState = .available) {
        switch state {
        case .question: notice = .ask
        case .available, .installing: notice = .available(version: "1.5.0")
        case .updated: notice = .none
        }
    }
}
