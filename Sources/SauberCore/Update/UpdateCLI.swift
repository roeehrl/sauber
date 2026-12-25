import Foundation

// PLACEHOLDER: replaced by the real `sauber update`.

public enum UpdateCLI {
    /// `sauber update [--check] [--yes] [--json]`. Returns the exit status.
    public static func run(arguments: [String], context: AppContext) async -> Int32 {
        print("sauber \(AppInfo.version)")
        return 0
    }
}
