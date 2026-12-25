import CoreServices
import Darwin
import Foundation

/// Facts about one file that the folder walk does not give: when it was last opened, where
/// it was downloaded from, and whether it shares its storage with a clone. Reads only, and
/// never the file's contents.
public enum FileFacts {
    // MARK: - Last opened

    /// When the file was last opened, as Spotlight tells it (`kMDItemLastUsedDate`). Finder
    /// and apps' Open panels keep this date. For a file that was never opened that way
    /// Spotlight may still answer, with an older date taken from the file itself, so callers
    /// weigh it against the access time. Nil when Spotlight knows nothing about the file.
    public static func lastUsedDate(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    /// When the file arrived in the folder it is in ("Date Added" in Finder). A copy keeps
    /// the dates of its original, so this is the only date that tells a file that came
    /// yesterday from one that has sat here for years. Nil where the volume keeps no such date.
    public static func dateAdded(_ path: String) -> Date? {
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_ADDEDTIME)
        var buffer = [UInt8](repeating: 0, count: 64)
        guard getattrlist(path, &request, &buffer, buffer.count, UInt32(FSOPT_NOFOLLOW)) == 0 else { return nil }
        return buffer.withUnsafeBytes { raw -> Date? in
            var offset = MemoryLayout<UInt32>.size
            let returned = raw.loadUnaligned(fromByteOffset: offset, as: attribute_set_t.self)
            offset += MemoryLayout<attribute_set_t>.size
            guard returned.commonattr & attrgroup_t(ATTR_CMN_ADDEDTIME) != 0 else { return nil }
            let time = raw.loadUnaligned(fromByteOffset: offset, as: timespec.self)
            guard time.tv_sec > 0 else { return nil }
            return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000)
        }
    }

    // MARK: - Where it came from

    /// The addresses a browser noted when it saved the file: the download itself, then the
    /// page it was linked from. Empty when the file was not downloaded.
    public static func whereFroms(_ path: String) -> [String] {
        let name = "com.apple.metadata:kMDItemWhereFroms"
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0, size <= 256 * 1024 else { return [] }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        guard read > 0 else { return [] }
        let plist = try? PropertyListSerialization.propertyList(from: data.prefix(read), options: [], format: nil)
        return (plist as? [Any])?.compactMap { $0 as? String } ?? []
    }

    /// The site a file was downloaded from, as a host name: "releases.ubuntu.com".
    public static func downloadHost(_ path: String) -> String? {
        host(in: whereFroms(path))
    }

    /// The host of the first address in the list that has one.
    static func host(in addresses: [String]) -> String? {
        for address in addresses {
            guard let host = URLComponents(string: address)?.host, !host.isEmpty else { continue }
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return nil
    }

    // MARK: - Shared storage

    /// How a file's storage is shared on APFS.
    public struct Sharing: Sendable, Equatable {
        /// Files with the same value are clones of each other: one set of blocks on disk.
        public var cloneID: UInt64
        /// What removing only this file gives back, as the file system reports it.
        public var privateBytes: Int64
        /// The file system says some of this file's blocks may belong to another file too.
        public var mayShareBlocks: Bool
    }

    /// Asks the file system how a file shares its storage. Nil where it cannot say (a volume
    /// that is not APFS, a file that vanished): the caller then treats the file as unshared.
    public static func sharing(_ path: String) -> Sharing? {
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        // With FSOPT_ATTR_CMN_EXTENDED the fork group carries the "extended common" attributes.
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE | ATTR_CMNEXT_CLONEID | ATTR_CMNEXT_EXT_FLAGS)

        var buffer = [UInt8](repeating: 0, count: 128)
        let options = UInt32(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)
        guard getattrlist(path, &request, &buffer, buffer.count, options) == 0 else { return nil }

        return buffer.withUnsafeBytes { raw -> Sharing? in
            // The reply is its own length, the set of attributes that came back, then the
            // values in the order of their bits.
            var offset = MemoryLayout<UInt32>.size
            let returned = raw.loadUnaligned(fromByteOffset: offset, as: attribute_set_t.self)
            offset += MemoryLayout<attribute_set_t>.size
            let wanted = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE | ATTR_CMNEXT_CLONEID)
            guard returned.forkattr & wanted == wanted else { return nil }

            let privateBytes = raw.loadUnaligned(fromByteOffset: offset, as: Int64.self)
            offset += MemoryLayout<Int64>.size
            let cloneID = raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
            offset += MemoryLayout<UInt64>.size
            var flags: UInt64 = 0
            if returned.forkattr & attrgroup_t(ATTR_CMNEXT_EXT_FLAGS) != 0 {
                flags = raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
            }
            return Sharing(cloneID: cloneID, privateBytes: max(privateBytes, 0), mayShareBlocks: flags & UInt64(EF_MAY_SHARE_BLOCKS) != 0)
        }
    }
}

/// Keeps a read from downloading an iCloud placeholder.
///
/// The folder walk already passes placeholders over. This closes the gap between the walk
/// and the read: while `body` runs, macOS fails a read of a file whose contents are in
/// iCloud instead of fetching them. The setting belongs to the calling thread and is put
/// back afterwards, so `body` must not suspend.
enum DatalessGuard {
    static func reading<T>(_ body: () throws -> T) rethrows -> T {
        let previous = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer {
            _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, max(previous, 0))
        }
        return try body()
    }

    /// Whether a file's contents are in iCloud and not on this Mac.
    static func isDataless(_ st: stat) -> Bool {
        st.st_flags & UInt32(SF_DATALESS) != 0
    }
}
