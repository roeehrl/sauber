import SwiftUI

/// Where the moving parts of a screen stand in a picture or in one frame of a film. On
/// screen there is none, and they move by the clock.
public struct StillMoment: Equatable, Sendable {
    /// The band of light over the tiles while a scan runs: 0 is before the left edge, 1 at the right.
    var sweep: Double
    /// How far a spinner has turned.
    var turn: Double
    /// How many of the tiles that were just cleared are empty.
    var emptied: Double

    public init(sweep: Double = 0.4, turn: Double = 0, emptied: Double = 1) {
        self.sweep = sweep
        self.turn = turn
        self.emptied = emptied
    }
}

public extension EnvironmentValues {
    @Entry var stillMoment: StillMoment?
}
