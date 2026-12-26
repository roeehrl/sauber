import Darwin
import Foundation

/// What an install is doing, apart from the four checks.
public enum UpdateStage: Sendable, Equatable {
    case fetchingList, downloading, openingImage, copying, replacing, cleaningUp
}

/// What an install reports while it runs.
public enum UpdateEvent: Sendable, Equatable {
    case stage(UpdateStage)
    case check(UpdateCheckStep, UpdateCheckState)
    /// `of` is the size the release gives for the file, or 0 when it does not say.
    case downloaded(bytes: Int64, of: Int64)
}

extension Updater {
    /// The largest files an install reads.
    static let checksumsLimit: Int64 = 1 << 20
    static let signatureLimit: Int64 = 4 << 10
    static let diskImageLimit: Int64 = 300 << 20

    /// The start of the name of the hidden work folder beside the installed app.
    public static let workFolderPrefix = ".sauber-update-"
    /// How old a work folder must be before the next start may clear it away. Younger ones
    /// may belong to an update that is running right now.
    static let leftoverAge: TimeInterval = 60 * 60
    /// The name of the old app inside the work folder when it had to be moved aside. When the
    /// two apps change places in one step, the old one has the new one's name there.
    static let asideName = "previous.app"
    /// The start of the name of a holding folder for a work folder on its way out.
    static let leftoverPrefix = "leftover-"

    /// A name for one install's folders: eight hex digits.
    static func newFolderID() -> String { UUID().uuidString.prefix(8).lowercased() }

    /// Whether `name` is `prefix` and an ID as `newFolderID` makes them. Nothing with
    /// another name is ever cleared away.
    static func isWorkFolderName(_ name: String, prefix: String) -> Bool {
        guard name.hasPrefix(prefix) else { return false }
        let id = name.dropFirst(prefix.count)
        return id.count == 8 && id.allSatisfy { "0123456789abcdef".contains($0) }
    }

    // MARK: - Before anything is downloaded

    /// Why this copy cannot replace itself, or nil when it can. Sauber replaces itself only
    /// when it runs from a Sauber.app, signed by a developer, in a folder it can write to.
    public func installBlocker() -> InstallBlocker? {
        guard let key = parts.publicKey, !key.isEmpty else { return .noReleaseKey }
        guard let bundle = parts.bundle, bundle.pathExtension == "app" else { return .notInApp }
        if bundle.path.contains("/AppTranslocation/") { return .translocated }
        if parts.system.isOnDiskImage(bundle) { return .onDiskImage }
        let parent = bundle.deletingLastPathComponent()
        guard access(parent.path, W_OK) == 0 else { return .notWritable(context.env.display(parent)) }
        guard parts.system.teamIdentifier(bundle) != nil else { return .notSignedByDeveloper }
        return nil
    }

    // MARK: - Install

    /// Downloads `release`, checks it four ways and puts it where this copy is.
    ///
    /// 1. checksums.txt is signed with the release key built into this copy.
    /// 2. The download's SHA-256 is in that list.
    /// 3. The new app is signed by the same Apple developer team as this one.
    /// 4. Gatekeeper accepts it.
    ///
    /// The new app is copied into a hidden work folder beside the installed one, checked
    /// there, and the two change places in one step. If anything fails, nothing is installed and
    /// this version keeps running. Work folders are cleared away either way.
    ///
    /// The caller opens the new version (`relaunch()`) and quits.
    public func install(
        _ release: Release, events: @escaping @Sendable (UpdateEvent) -> Void = { _ in }
    ) async throws -> InstalledUpdate {
        guard !context.isDemo else { throw UpdateError.demo }
        if let blocker = installBlocker() { throw UpdateError.blocked(blocker) }
        guard let bundle = parts.bundle else { throw UpdateError.blocked(.notInApp) }
        guard UpdateVersion.isNewer(release.version, than: parts.currentVersion) else {
            throw UpdateError.alreadyNewest(parts.currentVersion)
        }

        let id = Self.newFolderID()
        var folders = WorkFolders(download: updatesFolder.appendingPathComponent(id))
        let outcome: Result<InstalledUpdate, any Error>
        do {
            outcome = .success(try await perform(release, bundle: bundle, id: id, folders: &folders, events: events))
        } catch {
            outcome = .failure(error)
        }

        events(.stage(.cleaningUp))
        // In a task of its own: an install that was stopped half-way must still be able to
        // eject the disk image and clear its folders away.
        let used = folders
        let left = await Task { await clearAway(used, installed: bundle) }.value
        var done = try outcome.get()
        if !left.isEmpty {
            done.leftBehind = left
            recordInstalled(done)
        }
        return done
    }

    /// Opens the new version after a moment. The caller quits right after.
    public func relaunch() throws {
        guard !context.isDemo else { throw UpdateError.demo }
        guard let bundle = parts.bundle else { throw UpdateError.blocked(.notInApp) }
        try parts.system.relaunch(bundle)
    }

    /// The folders one install makes, so they can be cleared away however it ends.
    private struct WorkFolders {
        /// In Sauber's own support folder: the download and the mount point.
        var download: URL
        /// Where the disk image is mounted, once it is.
        var mount: URL?
        /// Beside the installed app: the new app before the swap, the old one after.
        var beside: URL?
    }

    private func perform(
        _ release: Release, bundle: URL, id: String, folders: inout WorkFolders,
        events: @escaping @Sendable (UpdateEvent) -> Void
    ) async throws -> InstalledUpdate {
        let imageName = UpdateAssets.diskImage(version: release.version)
        guard let image = release.asset(imageName) else {
            throw UpdateError.missingAsset(tag: release.tag, name: imageName)
        }
        guard let list = release.asset(UpdateAssets.checksums) else {
            throw UpdateError.missingAsset(tag: release.tag, name: UpdateAssets.checksums)
        }
        guard let signature = release.asset(UpdateAssets.signature) else {
            throw UpdateError.unsigned(tag: release.tag)
        }
        let client = self.client
        let publicKey = parts.publicKey
        let system = parts.system

        // 1. The signed list of checksums.
        events(.stage(.fetchingList))
        let checksums = try await check(.releaseSignature, events) {
            let checksums = try await client.data(of: list, limit: Self.checksumsLimit)
            let signed = try await client.data(of: signature, limit: Self.signatureLimit)
            try ReleaseSignature.verify(checksums: checksums, signature: signed, publicKey: publicKey)
            return checksums
        }
        let expected: String
        do {
            expected = try Checksums.digest(for: imageName, in: checksums)
        } catch {
            events(.check(.checksum, .failed(UpdateError.text(error))))
            throw error
        }

        // The download, into Sauber's own folder.
        try Task.checkCancellation()
        try FileManager.default.createDirectory(
            at: folders.download, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // A fixed name: nothing GitHub says becomes part of a path.
        let file = folders.download.appendingPathComponent("download.dmg")
        events(.stage(.downloading))
        try await client.download(image, to: file, limit: Self.diskImageLimit) { bytes in
            events(.downloaded(bytes: bytes, of: image.bytes))
        }

        // 2. The download is the file the list names.
        try await check(.checksum, events) {
            guard try Checksums.sha256(of: file) == expected else { throw UpdateError.checksumMismatch(imageName) }
        }

        // The new app, out of the disk image and into a work folder beside the old one.
        try Task.checkCancellation()
        events(.stage(.openingImage))
        let mount = folders.download.appendingPathComponent("mnt")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        folders.mount = mount
        try await system.attach(file, mount)
        let source = mount.appendingPathComponent(UpdateAssets.appName)
        guard FSScan.isFolder(source) else { throw UpdateError.noAppInImage }

        let beside = bundle.deletingLastPathComponent().appendingPathComponent(Self.workFolderPrefix + id)
        guard mkdir(beside.path, 0o700) == 0 else {
            throw UpdateError.blocked(.notWritable(context.env.display(bundle.deletingLastPathComponent())))
        }
        folders.beside = beside
        let staged = beside.appendingPathComponent(UpdateAssets.appName)
        events(.stage(.copying))
        try await system.copyApp(source, staged)
        try Self.confirm(staged, is: release.version)

        // 3. The same developer signed it.
        try await check(.developer, events) {
            guard let team = system.teamIdentifier(bundle) else { throw UpdateError.blocked(.notSignedByDeveloper) }
            try system.verifyCodeSignature(staged, team)
        }

        // 4. macOS accepts it.
        try await check(.notarization, events) {
            try await system.assess(staged)
        }

        // The swap. From here on the new version is in place.
        try Task.checkCancellation()
        events(.stage(.replacing))
        try BundleSwap.swap(
            installed: bundle, staged: staged, aside: beside.appendingPathComponent(Self.asideName),
            exchange: parts.exchange, rename: parts.rename)

        let done = InstalledUpdate(from: parts.currentVersion, to: release.version, date: context.env.now())
        recordInstalled(done)
        await context.log.record(ActivityEntry(
            date: done.date, kind: .update, title: L("Update Sauber"), result: L("Updated \(done.from) to \(done.to)")))
        return done
    }

    /// Runs one of the four checks and reports how it went.
    private func check<T: Sendable>(
        _ step: UpdateCheckStep, _ events: @escaping @Sendable (UpdateEvent) -> Void,
        _ body: @Sendable () async throws -> T
    ) async throws -> T {
        events(.check(step, .running))
        do {
            let value = try await body()
            events(.check(step, .passed))
            return value
        } catch {
            events(.check(step, .failed(UpdateError.text(error))))
            throw error
        }
    }

    /// The copied app must be Sauber, in the version the release says it is.
    private static func confirm(_ app: URL, is version: String) throws {
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        let id = info?["CFBundleIdentifier"] as? String
        let found = info?["CFBundleShortVersionString"] as? String
        guard id == AppInfo.bundleID, found == version else {
            let holds = [id ?? L("something that is not an app"), found].compactMap(\.self).joined(separator: " ")
            throw UpdateError.wrongApp(L("\(holds), not Sauber \(version)"))
        }
    }

    // MARK: - Clearing away

    /// Ejects the disk image and removes an install's folders. Returns what had to stay.
    private func clearAway(_ folders: WorkFolders, installed: URL) async -> [String] {
        var left: [String] = []
        var beside = folders.beside
        if let work = beside, !FSScan.exists(installed) {
            // Neither the new app nor the old one could be put in place: the work folder
            // holds the only copy the user has. Never remove it.
            left.append(context.env.display(work))
            beside = nil
        }
        var download: URL? = folders.download
        if let mount = folders.mount, !(await parts.system.detach(mount)) {
            // Still mounted: leave the folder that holds the mount point alone.
            left.append(context.env.display(folders.download))
            download = nil
        }
        left += await discard(beside: beside, download: download)
        return left
    }

    /// Removes work folders, through the clean engine like everything Sauber removes.
    ///
    /// The engine does not delete outside the home folder, and the work folder beside the
    /// app is usually in /Applications. So that folder is first moved (one rename, no copy)
    /// into Sauber's own support folder, and removed from there. If it cannot be moved it
    /// is left where it is and named in the result.
    func discard(beside: URL?, download: URL?) async -> [String] {
        guard !context.isDemo else { return [] }
        var left: [String] = []
        var remove: [URL] = []
        let safety = PathSafety(env: context.env)

        if let beside, FSScan.exists(beside) {
            if safety.isSafe(beside, method: .delete) {
                remove.append(beside)
            } else {
                let holding = download ?? updatesFolder.appendingPathComponent(Self.leftoverPrefix + Self.newFolderID())
                do {
                    try FileManager.default.createDirectory(at: holding, withIntermediateDirectories: true)
                    try parts.rename(beside, holding.appendingPathComponent(beside.lastPathComponent))
                    if download == nil { remove.append(holding) }
                } catch {
                    left.append(context.env.display(beside))
                }
            }
        }
        if let download, FSScan.exists(download) { remove.append(download) }
        guard !remove.isEmpty else { return left }

        let summary = await context.engine.run(
            [CleanRequest(
                id: "update-leftovers", section: .applications, title: L("Update leftovers"), paths: remove, method: .delete)],
            logTitle: L("Remove update leftovers"))
        left += summary.outcomes.flatMap(\.failures)
        return left
    }

    /// Clears away what an interrupted update left: work folders beside the app and in
    /// Sauber's support folder that are more than an hour old. Call it at start-up.
    public func cleanUpLeftovers() async {
        guard !context.isDemo else { return }
        let cutoff = context.env.now().addingTimeInterval(-Self.leftoverAge)
        func isOld(_ url: URL) -> Bool {
            guard FSScan.isFolder(url),
                  let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            else { return false }
            return modified < cutoff
        }

        // Only while the app is in its place: otherwise a work folder may hold the last copy.
        if let bundle = parts.bundle, FSScan.exists(bundle) {
            for folder in FSScan.children(bundle.deletingLastPathComponent())
            where Self.isWorkFolderName(folder.lastPathComponent, prefix: Self.workFolderPrefix) && isOld(folder) {
                _ = await discard(beside: folder, download: nil)
            }
        }
        // A link in place of Sauber's own folder leads to somebody else's files.
        guard FSScan.isFolder(updatesFolder) else { return }
        for folder in FSScan.children(updatesFolder) where isOld(folder) {
            let name = folder.lastPathComponent
            guard Self.isWorkFolderName(name, prefix: "") || Self.isWorkFolderName(name, prefix: Self.leftoverPrefix) else { continue }
            // A disk image may still be mounted inside. If it will not eject, leave it.
            guard await parts.system.detach(folder.appendingPathComponent("mnt")) else { continue }
            _ = await discard(beside: nil, download: folder)
        }
    }
}
