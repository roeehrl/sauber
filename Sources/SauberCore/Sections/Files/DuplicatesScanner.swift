import Foundation

/// Finds files that exist more than once, and photos that look alike. Reads only.
///
/// Identical files are found in four steps, each cheaper than the next and each throwing
/// out files that cannot have a twin:
/// 1. the same length;
/// 2. the same first and last 64 KB;
/// 3. the same SHA-256 over the whole file;
/// 4. what the copies share on disk, so "frees" is what removing them really returns, and
///    whether they are part of a code project or an app's library.
///
/// Several names for one file (hard links) count as one file. The scan stops as soon as its
/// task is cancelled and then reports nothing.
public struct DuplicatesScanner: Sendable {
    public let context: AppContext

    /// How many files are read at the same time.
    static let readers = 4

    /// The folders the similar-photo search looks in, below home.
    public static let photoFolders = ["Pictures", "Desktop", "Downloads", "Documents"]

    public init(context: AppContext) {
        self.context = context
    }

    /// A file the walk found, with what is needed to compare and to describe it.
    struct Candidate: Sendable, Hashable {
        var path: String
        var logicalBytes: Int64
        var bytes: Int64
        var inode: UInt64
        var device: Int32
        var links: Int
        var created: Date
        var modified: Date

        init(_ entry: FSEntry) {
            path = entry.path
            logicalBytes = entry.logicalBytes
            bytes = entry.bytes
            inode = entry.inode
            device = entry.device
            links = entry.links
            created = entry.created
            modified = entry.modified
        }

        var name: String { (path as NSString).lastPathComponent }
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DuplicatesReport {
        if context.isDemo { return .demo() }

        let settings = context.settings.value
        let minimumBytes = max(settings.duplicateMinimumBytes, 1)
        let env = context.env
        let photoRoots = Self.photoFolders.map { env.home.appendingPathComponent($0).path + "/" }

        // Step 0: list the files.
        var candidates: [Candidate] = []
        var photos: [Candidate] = []
        progress("Listing files")
        let unreadable = FileWalker(context: context).walk(enteringFolder: { progress("Listing files in \($0)") }) { entry in
            if entry.logicalBytes >= minimumBytes { candidates.append(Candidate(entry)) }
            if entry.logicalBytes >= SimilarPhotos.minimumBytes, entry.logicalBytes <= SimilarPhotos.maximumBytes,
               FileKind.photoExtensions.contains((entry.name as NSString).pathExtension.lowercased()),
               photoRoots.contains(where: { entry.path.hasPrefix($0) }) {
                photos.append(Candidate(entry))
            }
        }
        if Task.isCancelled { return DuplicatesReport(keep: settings.keepDuplicate) }

        let exact = await exactSets(candidates, progress: progress)
        if Task.isCancelled { return DuplicatesReport(keep: settings.keepDuplicate) }

        let (similar, skipped) = await similarSets(photos, exact: exact, progress: progress)
        if Task.isCancelled { return DuplicatesReport(keep: settings.keepDuplicate) }

        return .found(
            exact: exact, similar: similar, keep: settings.keepDuplicate, unreadable: unreadable,
            photosSkipped: skipped)
    }

    // MARK: - Identical files

    func exactSets(_ candidates: [Candidate], progress: @escaping @Sendable (String) -> Void) async -> [DuplicateSet] {
        let safety = PathSafety(env: context.env)

        // Step 1: the same length. Names for one and the same file are folded into one, and
        // a file the engine would refuse to move takes no part.
        var pool: [Candidate] = []
        for group in Dictionary(grouping: candidates, by: \.logicalBytes).values where group.count > 1 {
            var seen = Set<FileID>()
            let distinct = group.sorted { $0.path < $1.path }.filter { candidate in
                seen.insert(FileID(device: candidate.device, inode: candidate.inode)).inserted
                    && safety.isSafe(URL(fileURLWithPath: candidate.path), method: .trash)
            }
            if distinct.count > 1 { pool += distinct }
        }
        guard !pool.isEmpty, !Task.isCancelled else { return [] }

        // Step 2: the same first and last 64 KB.
        progress("Comparing \(ByteFormat.count(pool.count)) files of the same size")
        let edges = await Bounded.map(pool, limit: Self.readers) { FileHasher.edgeDigest(path: $0.path, size: $0.logicalBytes) }
        if Task.isCancelled { return [] }
        var byEdge: [Fingerprint: [Candidate]] = [:]
        for (candidate, digest) in zip(pool, edges) {
            guard let digest = digest ?? nil else { continue }
            byEdge[Fingerprint(bytes: candidate.logicalBytes, digest: digest), default: []].append(candidate)
        }

        // Step 3: the same contents. A file small enough to have been read whole in step 2
        // is not read again.
        var byContent: [Fingerprint: [Candidate]] = [:]
        var toRead: [Candidate] = []
        for (print, group) in byEdge where group.count > 1 {
            if FileHasher.edgeCoversWholeFile(size: print.bytes) {
                byContent[print] = group
            } else {
                toRead += group
            }
        }
        toRead.sort { $0.path < $1.path }
        let total = toRead.count
        let digests = await Bounded.map(toRead, limit: Self.readers) {
            FileHasher.fullDigest(path: $0.path, size: $0.logicalBytes)
        } finished: { done, candidate in
            progress("Reading \(candidate.name) · \(ByteFormat.count(done)) of \(ByteFormat.count(total))")
        }
        if Task.isCancelled { return [] }
        for (candidate, digest) in zip(toRead, digests) {
            guard let digest = digest ?? nil else { continue }
            byContent[Fingerprint(bytes: candidate.logicalBytes, digest: digest), default: []].append(candidate)
        }

        // Step 4: describe the sets, with what the copies share on disk.
        let keep = context.settings.value.keepDuplicate
        var places = ManagedPlaces(env: context.env)
        var sets: [DuplicateSet] = []
        for (print, group) in byContent where group.count > 1 {
            let copies = group.map { copy($0, partOf: places.owner(ofFile: $0.path)) }
            let oldest = copies.min { ($0.created, $0.path) < ($1.created, $1.path) }
            sets.append(DuplicateSet(
                id: print.digest.map { String(format: "%02x", $0) }.joined(), match: .exact,
                name: oldest?.name ?? group[0].name, kind: .of(oldest?.name ?? group[0].name), copies: copies))
        }
        let plan = DuplicatePlan(sets: sets, keep: keep)
        return sets.sorted { a, b in
            let (fa, fb) = (plan.potentialFrees(a), plan.potentialFrees(b))
            return fa != fb ? fa > fb : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// One file as a copy in a set, with how it shares its storage.
    func copy(_ candidate: Candidate, partOf: String?) -> DuplicateCopy {
        let sharing = FileFacts.sharing(candidate.path)
        // Only a file that may share blocks belongs to a clone family. For every other file
        // removing it returns all of its space.
        let shares = sharing?.mayShareBlocks == true
        return DuplicateCopy(
            path: candidate.path, displayPath: context.env.display(URL(fileURLWithPath: candidate.path)),
            created: candidate.created, modified: candidate.modified, logicalBytes: candidate.logicalBytes,
            bytes: candidate.bytes,
            privateBytes: shares ? min(sharing?.privateBytes ?? candidate.bytes, candidate.bytes) : candidate.bytes,
            cloneID: shares ? sharing?.cloneID : nil,
            cloneFamilySize: shares ? sharing?.familySize : nil, hardLinks: candidate.links,
            inode: candidate.inode, partOf: partOf)
    }

    // MARK: - Similar photos

    /// Sets of photos that look alike, and how many photos were left out because there were
    /// more than the search compares.
    func similarSets(
        _ photos: [Candidate], exact: [DuplicateSet], progress: @escaping @Sendable (String) -> Void
    ) async -> ([DuplicateSet], Int) {
        let safety = PathSafety(env: context.env)
        // One name per file, largest first: the largest is the best version of a picture, and
        // above the cap the largest are where the space is.
        var seen = Set<FileID>()
        let ordered = photos
            .sorted { ($0.logicalBytes, $1.path) > ($1.logicalBytes, $0.path) }
            .filter { seen.insert(FileID(device: $0.device, inode: $0.inode)).inserted }
            .filter { safety.isSafe(URL(fileURLWithPath: $0.path), method: .trash) }
        let compared = Array(ordered.prefix(SimilarPhotos.maximumPhotos))
        let skipped = ordered.count - compared.count
        guard compared.count > 1, !Task.isCancelled, SimilarPhotos.works else { return ([], skipped) }

        let total = compared.count
        progress("Looking at \(ByteFormat.count(total)) photos")
        let prints = await Bounded.map(compared, limit: Self.readers) {
            SimilarPhotos.featurePrint(path: $0.path, size: $0.logicalBytes)
        } finished: { done, _ in
            if done % 10 == 0 || done == total {
                progress("Looking at photos · \(ByteFormat.count(done)) of \(ByteFormat.count(total))")
            }
        }
        // Without an answer from Vision there is nothing to compare.
        if Task.isCancelled || SimilarPhotos.gaveUp.withLock({ $0 }) { return ([], skipped) }

        // A group whose photos are all in one set of identical files is already listed there.
        var exactSetOf: [String: String] = [:]
        for set in exact {
            for copy in set.copies { exactSetOf[copy.path] = set.id }
        }

        var places = ManagedPlaces(env: context.env)
        var sets: [DuplicateSet] = []
        for group in SimilarPhotos.groups(prints.map { $0 ?? nil }) {
            let members = group.map { compared[$0] }
            let exactIDs = members.map { exactSetOf[$0.path] }
            if let first = exactIDs[0], exactIDs.allSatisfy({ $0 == first }) { continue }
            let copies = members.map { copy($0, partOf: places.owner(ofFile: $0.path)) }
            let oldest = copies.min { ($0.created, $0.path) < ($1.created, $1.path) }
            let name = oldest?.name ?? members[0].name
            sets.append(DuplicateSet(id: "similar:" + members[0].path, match: .similar, name: name, kind: .of(name), copies: copies))
        }
        let plan = DuplicatePlan(sets: sets, keep: context.settings.value.keepDuplicate)
        return (sets.sorted { plan.potentialFrees($0) > plan.potentialFrees($1) }, skipped)
    }
}

/// A file as the file system knows it, whatever it is called.
private struct FileID: Hashable {
    var device: Int32
    var inode: UInt64
}

/// A length and a digest: what two files must share to go on to the next step.
private struct Fingerprint: Hashable {
    var bytes: Int64
    var digest: Data
}
