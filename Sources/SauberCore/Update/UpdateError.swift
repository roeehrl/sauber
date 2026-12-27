import Foundation

/// Why this copy of Sauber cannot replace itself. Found before anything is downloaded.
public enum InstallBlocker: Sendable, Equatable, CustomStringConvertible {
    /// Built without the release key: it can check, but it cannot verify a download.
    case noReleaseKey
    /// Not running from inside Sauber.app (a development build, a test).
    case notInApp
    /// macOS runs the app from a temporary, read-only copy (App Translocation).
    case translocated
    /// Opened straight from the disk image it was downloaded in.
    case onDiskImage
    /// The folder the app is in cannot be written to.
    case notWritable(String)
    /// The running copy has no developer signature to compare a new one with.
    case notSignedByDeveloper

    public var description: String {
        switch self {
        case .noReleaseKey:
            L("This copy of Sauber was built without the release key, so it can check for new versions but cannot verify and install one. Download the new version from the release page.")
        case .notInApp:
            L("This copy is not running from Sauber.app, so there is nothing to replace. Download the new version from the release page.")
        case .translocated:
            L("macOS is running Sauber from a temporary, read-only place. Move Sauber to the Applications folder, open it from there and update again.")
        case .onDiskImage:
            L("Sauber is running from its disk image. Drag it to the Applications folder, open it from there and update again.")
        case .notWritable(let folder):
            L("Sauber cannot write to \(folder), so it cannot replace itself there. Download the new version from the release page.")
        case .notSignedByDeveloper:
            L("This copy is not signed by a developer, so Sauber cannot check that a new version comes from the same one. Download the new version from the release page.")
        }
    }
}

/// Everything that can stop a check or an install, in words the user can act on.
public enum UpdateError: Error, Sendable, Equatable, CustomStringConvertible {
    // Looking for a release
    /// The repository is private and there is no token to read it with.
    case needsToken
    /// There is a token, but it cannot see the repository.
    case tokenCannotSeeRepository
    /// GitHub refused the token (expired or revoked).
    case tokenRefused
    /// What was pasted cannot be a token.
    case notAToken
    case noReleases
    /// The network is down, or GitHub did not answer in time.
    case offline(String)
    case github(Int)
    case notHTTPS(String)
    case tooLarge(String)
    case unreadableRelease(String)

    // Checking a release
    case missingAsset(tag: String, name: String)
    case unsigned(tag: String)
    case badReleaseKey
    case badSignature
    case noChecksum(String)
    case checksumMismatch(String)
    case codeSignatureInvalid(String)
    case gatekeeperRejected(String)

    // Installing
    case blocked(InstallBlocker)
    case alreadyNewest(String)
    case imageFailed(String)
    case noAppInImage
    /// The disk image holds another app, or another version than the release says.
    case wrongApp(String)
    case copyFailed(String)
    case cannotReplace(String)
    case swapFailed(String)
    case relaunchFailed(String)
    /// Sample data is showing: nothing is fetched or installed.
    case demo

    public var description: String {
        switch self {
        case .needsToken:
            L("The releases of Sauber are in a private GitHub repository. Store a read-only GitHub token to check for new versions.")
        case .tokenCannotSeeRepository:
            L("The GitHub token cannot see \(AppInfo.repository). Store a token that can read that repository.")
        case .tokenRefused:
            L("GitHub refused the token. It may have expired: store a new one.")
        case .notAToken:
            L("That does not look like a GitHub token: a token is one run of letters, digits and marks, without spaces.")
        case .noReleases:
            L("No Sauber release is published yet.")
        case .offline(let why):
            L("The list of versions could not be reached: \(why)")
        case .github(let status):
            status == 403 || status == 429
                ? L("Too many checks for now (the server answered \(status)). Try again later.")
                : L("The check for new versions failed: the server answered \(status).")
        case .notHTTPS(let url):
            L("Refusing a download that is not HTTPS: \(url)")
        case .tooLarge(let what):
            L("\(what) is larger than a release file should be; not installing.")
        case .unreadableRelease(let why):
            L("The list of versions could not be read: \(why)")
        case .missingAsset(let tag, let name):
            L("Release \(tag) has no \(name); not installing.")
        case .unsigned(let tag):
            L("Release \(tag) is not signed (no checksums.txt.sig); not installing.")
        case .badReleaseKey:
            L("The release key built into this copy cannot be read; not installing.")
        case .badSignature:
            L("checksums.txt is not signed with the release key built into this copy; not installing.")
        case .noChecksum(let name):
            L("checksums.txt has no entry for \(name); not installing.")
        case .checksumMismatch(let name):
            L("\(name) does not match checksums.txt; not installing.")
        case .codeSignatureInvalid(let why):
            L("The new app's code signature was not accepted: \(why); not installing.")
        case .gatekeeperRejected(let why):
            why.isEmpty
                ? L("macOS does not accept the new app; not installing.")
                : L("macOS does not accept the new app (\(why)); not installing.")
        case .blocked(let blocker):
            blocker.description
        case .alreadyNewest(let version):
            L("Sauber \(version) is already the newest version.")
        case .imageFailed(let why):
            L("The disk image could not be opened: \(why)")
        case .noAppInImage:
            L("The disk image has no Sauber.app; not installing.")
        case .wrongApp(let why):
            L("The disk image holds \(why); not installing.")
        case .copyFailed(let why):
            L("The new app could not be copied: \(why)")
        case .cannotReplace(let why):
            L("Sauber could not be replaced: \(why). Download the new version from the release page instead.")
        case .swapFailed(let why):
            L("The new app could not be put in place: \(why). The version you had is back where it was.")
        case .relaunchFailed(let why):
            L("Sauber could not reopen itself: \(why)")
        case .demo:
            L("Sample data is showing; nothing is fetched or installed.")
        }
    }

    /// Whether storing a GitHub token is what gets past this.
    public var wantsToken: Bool {
        switch self {
        case .needsToken, .tokenCannotSeeRepository, .tokenRefused: true
        default: false
        }
    }

    /// Any error as one plain sentence.
    public static func text(_ error: any Error) -> String {
        if let e = error as? UpdateError { return e.description }
        if let e = error as? ProcessRunnerError { return e.description }
        if let e = error as? KeychainError { return e.description }
        if error is CancellationError { return L("Stopped.") }
        return error.localizedDescription
    }
}
