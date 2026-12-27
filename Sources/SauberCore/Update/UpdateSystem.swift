import DiskArbitration
import Foundation

/// The parts of macOS an install uses: code signatures, Gatekeeper, disk images, copying
/// an app, opening it again. Collected here so tests can stand in for each of them and run
/// a whole install on a folder of fixtures.
public struct UpdateSystem: Sendable {
    /// The Apple developer team that signed an app, or nil.
    public var teamIdentifier: @Sendable (URL) -> String?
    /// Throws unless the app has a valid signature made by the team.
    public var verifyCodeSignature: @Sendable (_ app: URL, _ team: String) throws -> Void
    /// Throws unless Gatekeeper accepts the app.
    public var assess: @Sendable (_ app: URL) async throws -> Void
    /// Mounts a disk image at a folder, read-only and hidden from Finder.
    public var attach: @Sendable (_ image: URL, _ mountPoint: URL) async throws -> Void
    /// Ejects what `attach` mounted. Returns whether it is gone.
    public var detach: @Sendable (_ mountPoint: URL) async -> Bool
    /// Copies an app, with everything macOS keeps beside the files (ditto).
    public var copyApp: @Sendable (_ from: URL, _ to: URL) async throws -> Void
    /// Whether a path is on a mounted disk image.
    public var isOnDiskImage: @Sendable (URL) -> Bool
    /// Opens the app again after a moment, so the running copy has time to quit.
    public var relaunch: @Sendable (_ app: URL) throws -> Void

    public init(
        teamIdentifier: @escaping @Sendable (URL) -> String?,
        verifyCodeSignature: @escaping @Sendable (URL, String) throws -> Void,
        assess: @escaping @Sendable (URL) async throws -> Void,
        attach: @escaping @Sendable (URL, URL) async throws -> Void,
        detach: @escaping @Sendable (URL) async -> Bool,
        copyApp: @escaping @Sendable (URL, URL) async throws -> Void,
        isOnDiskImage: @escaping @Sendable (URL) -> Bool,
        relaunch: @escaping @Sendable (URL) throws -> Void
    ) {
        self.teamIdentifier = teamIdentifier
        self.verifyCodeSignature = verifyCodeSignature
        self.assess = assess
        self.attach = attach
        self.detach = detach
        self.copyApp = copyApp
        self.isOnDiskImage = isOnDiskImage
        self.relaunch = relaunch
    }

    /// The real Mac.
    public static let live = UpdateSystem(
        teamIdentifier: { CodeSignature.teamIdentifier(of: $0) },
        verifyCodeSignature: { try CodeSignature.verify($0, team: $1) },
        assess: { try await Gatekeeper.assess($0) },
        attach: { try await DiskImage.attach($0, at: $1) },
        detach: { await DiskImage.detach($0) },
        copyApp: { try await DiskImage.copyApp(from: $0, to: $1) },
        isOnDiskImage: { DiskImage.holds($0) },
        relaunch: { try Relaunch.open($0) }
    )

    /// For a system that is not the real Mac (tests, the demo): every step refuses, so
    /// nothing is ever started by accident.
    public static let unavailable = UpdateSystem(
        teamIdentifier: { _ in nil },
        verifyCodeSignature: { _, _ in throw UpdateError.demo },
        assess: { _ in throw UpdateError.demo },
        attach: { _, _ in throw UpdateError.demo },
        detach: { _ in true },
        copyApp: { _, _ in throw UpdateError.demo },
        isOnDiskImage: { _ in false },
        relaunch: { _ in throw UpdateError.demo }
    )
}

/// Disk images and the app inside them, through the system's own tools. The paths are
/// fixed: nothing found earlier in a search path may stand in for them.
public enum DiskImage {
    static let diskutil = URL(fileURLWithPath: "/usr/sbin/diskutil")
    static let hdiutil = URL(fileURLWithPath: "/usr/bin/hdiutil")
    static let ditto = URL(fileURLWithPath: "/usr/bin/ditto")

    /// Mounts `image` at `mountPoint`, read-only and hidden. macOS 27 has
    /// `diskutil image attach` for this and deprecates `hdiutil attach`, which stays as the
    /// fallback, and is what mounts the image on a macOS whose diskutil has no `image`.
    public static func attach(_ image: URL, at mountPoint: URL) async throws {
        let first = try? await ProcessRunner.run(
            diskutil, ["image", "attach", "--readOnly", "--nobrowse", "--mountPoint", mountPoint.path, image.path],
            timeout: 120)
        // An older diskutil does not know `image`; only a mounted image counts as done.
        if first?.ok == true, isMountPoint(mountPoint) { return }
        try Task.checkCancellation()
        let second: ProcessOutput
        do {
            second = try await ProcessRunner.run(
                hdiutil, ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mountPoint.path, image.path],
                timeout: 120)
        } catch {
            throw UpdateError.imageFailed(UpdateError.text(error))
        }
        guard second.ok else {
            // The reason is the last line; before it hdiutil says that it is deprecated.
            let reason = second.errorText.split(whereSeparator: \.isNewline).last.map(String.init)
            throw UpdateError.imageFailed(reason ?? L("hdiutil ended with status \(String(second.status))"))
        }
    }

    /// Ejects the image mounted at `mountPoint`. True when nothing is mounted there any more.
    public static func detach(_ mountPoint: URL) async -> Bool {
        guard isMountPoint(mountPoint) else { return true }
        if let r = try? await ProcessRunner.run(diskutil, ["eject", mountPoint.path], timeout: 60), r.ok { return true }
        _ = try? await ProcessRunner.run(hdiutil, ["detach", "-force", mountPoint.path], timeout: 60)
        return !isMountPoint(mountPoint)
    }

    public static func copyApp(from: URL, to: URL) async throws {
        let result: ProcessOutput
        do {
            result = try await ProcessRunner.run(ditto, [from.path, to.path], timeout: 600)
        } catch {
            throw UpdateError.copyFailed(UpdateError.text(error))
        }
        guard result.ok else {
            throw UpdateError.copyFailed(result.errorText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Whether a volume is mounted at the folder: it is on another device than its parent.
    public static func isMountPoint(_ folder: URL) -> Bool {
        var here = stat(), above = stat()
        guard lstat(folder.path, &here) == 0, lstat(folder.deletingLastPathComponent().path, &above) == 0 else {
            return false
        }
        return here.st_dev != above.st_dev
    }

    /// Whether `url` is on a mounted disk image, asked of Disk Arbitration.
    public static func holds(_ url: URL) -> Bool {
        guard let volume = try? url.resourceValues(forKeys: [.volumeURLKey]).volume,
              let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, volume as CFURL),
              let description = DADiskCopyDescription(disk) as? [String: Any]
        else { return false }
        // Only the model tells: the connection of a disk image is "Virtual Interface", and
        // so may be that of a virtual machine's own startup disk.
        return description[kDADiskDescriptionDeviceModelKey as String] as? String == "Disk Image"
    }
}

/// Opening the app again after an update.
public enum Relaunch {
    /// Starts a small program that waits a second and then opens the app, and returns at
    /// once. The wait gives the running copy time to quit, so macOS opens the new one.
    ///
    /// This is the one place Sauber uses a shell, because something has to outlive the app
    /// and wait. The script is fixed and the app's path is handed over as an argument, so
    /// nothing in the path is ever interpreted.
    public static func open(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", #"/bin/sleep 1; exec /usr/bin/open -n "$0""#, app.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw UpdateError.relaunchFailed(error.localizedDescription)
        }
    }
}
