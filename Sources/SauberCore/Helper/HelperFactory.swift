import Foundation

public enum HelperFactory {
    /// The helper this copy of Sauber can use. The real one needs two things: to be running
    /// inside Sauber.app, and to be signed by a developer team, because the helper only
    /// answers code signed by its own team. A build without both (`swift build`, tests, an
    /// ad hoc signature) gets the stand-in that says the helper is not available.
    public static func make() -> any PrivilegedHelper {
        guard AppInfo.appBundleURL != nil,
              let team = HelperSigning.ownTeamIdentifier(),
              let client = SauberHelperClient(team: team)
        else { return UnavailableHelper() }
        return client
    }
}
