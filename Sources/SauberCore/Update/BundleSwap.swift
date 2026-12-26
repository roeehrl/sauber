import Darwin
import Foundation

/// Puts a new app where the installed one is. The two change places in one step, so at no
/// moment is there half an app, or none. A volume that cannot do that gets two renames, and
/// the old app is put back if the second one fails.
public enum BundleSwap {
    /// Moves something to a new name on the same volume.
    public typealias Rename = @Sendable (_ from: URL, _ to: URL) throws -> Void
    /// Makes two things on the same volume change places.
    public typealias Exchange = @Sendable (_ one: URL, _ other: URL) throws -> Void

    /// - `installed`: the app in its place, for example /Applications/Sauber.app.
    /// - `staged`: the verified new app, in the work folder beside it.
    /// - `aside`: where the old app goes if it takes two renames, also in the work folder.
    ///   Nothing may be there.
    ///
    /// On return the new app is at `installed` and the old one in the work folder, at
    /// `staged` or at `aside`. On a throw, the old app is at `installed` (unless the error
    /// says otherwise).
    public static func swap(
        installed: URL, staged: URL, aside: URL, exchange: Exchange = posixExchange, rename: Rename = posixRename
    ) throws {
        do {
            try exchange(staged, installed)
            return
        } catch let error as POSIXError where error.code == .ENOTSUP || error.code == .EINVAL {
            // Not on this volume. Nothing has changed: go the long way.
        } catch {
            throw UpdateError.cannotReplace(
                "\(installed.path) could not be exchanged for the new version (\(UpdateError.text(error)))")
        }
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

    /// renamex_np(2) with RENAME_SWAP: both change places or neither does, also when the Mac
    /// loses power in the middle.
    public static let posixExchange: Exchange = { one, other in
        guard renamex_np(one.path, other.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// rename(2): atomic, never copies, and fails rather than cross to another volume.
    public static let posixRename: Rename = { from, to in
        guard Darwin.rename(from.path, to.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
