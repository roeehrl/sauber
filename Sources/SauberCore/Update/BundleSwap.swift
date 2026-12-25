import Darwin
import Foundation

/// Puts a new app where the installed one is, with two renames, and puts the old one back
/// if the second rename fails. Renames within one folder tree on one volume are atomic, so
/// at no moment is there half an app.
public enum BundleSwap {
    /// Moves something to a new name on the same volume.
    public typealias Rename = @Sendable (_ from: URL, _ to: URL) throws -> Void

    /// - `installed`: the app in its place, for example /Applications/Sauber.app.
    /// - `staged`: the verified new app, in the work folder beside it.
    /// - `aside`: where the old app goes, also in the work folder. Nothing may be there.
    ///
    /// On return the new app is at `installed` and the old one at `aside`. On a throw, the
    /// old app is at `installed` again (unless the error says otherwise).
    public static func swap(installed: URL, staged: URL, aside: URL, rename: Rename = posixRename) throws {
        do {
            try rename(installed, aside)
        } catch {
            throw UpdateError.cannotReplace("\(installed.path) could not be moved aside (\(UpdateError.text(error)))")
        }
        do {
            try rename(staged, installed)
        } catch {
            let why = UpdateError.text(error)
            do {
                try rename(aside, installed)
            } catch {
                throw UpdateError.cannotReplace(
                    "the new app could not be put in place (\(why)) and the old one could not be moved back "
                        + "(\(UpdateError.text(error))); it is at \(aside.path)")
            }
            throw UpdateError.swapFailed(why)
        }
    }

    /// rename(2): atomic, never copies, and fails rather than cross to another volume.
    public static let posixRename: Rename = { from, to in
        guard Darwin.rename(from.path, to.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
