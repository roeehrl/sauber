import Foundation

// PLACEHOLDER: replaced by the real connection to the helper.

public enum HelperFactory {
    /// The helper this copy of Sauber can use.
    public static func make() -> any PrivilegedHelper {
        UnavailableHelper()
    }
}
