import Observation
import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real access model. `fullDiskAccess`, `refresh()` and
// `loadDemo()` are the contract the shell relies on.

/// Whether macOS lets Sauber read the folders it guards.
@Observable
public final class AccessModel {
    public enum State: Sendable, Equatable { case unknown, granted, missing }

    public let context: AppContext
    public private(set) var fullDiskAccess: State = .unknown

    public init(context: AppContext) {
        self.context = context
    }

    /// Looks again. Call when the app becomes active.
    public func refresh() {}

    public func loadDemo() {
        fullDiskAccess = .granted
    }
}
