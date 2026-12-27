import Foundation

/// What was measured or removed below a folder.
public struct SecureTally: Sendable, Equatable {
    /// Space on disk.
    public var bytes: Int64 = 0
    /// Files and links. Folders are not counted.
    public var items: Int = 0
    /// What could not be removed, with the reason. Only the first few are kept.
    public var failures: [String] = []

    public init() {}

    public mutating func add(_ other: SecureTally) {
        bytes += other.bytes
        items += other.items
        for failure in other.failures { fail(failure) }
    }

    public mutating func fail(_ message: String) {
        if failures.count < 20 { failures.append(message) }
    }
}

/// A folder held open by the root helper, and the only way the helper measures or removes
/// anything. Every step is taken from the open folder to a name inside it, and never
/// through a link, so a link that someone plants (or swaps in while the helper works)
/// cannot lead it anywhere else. /Library/Caches is writable by every user, which is why
/// this cannot be done by path.
public final class SecureFolder {
    /// Folders nested deeper than this are left alone.
    public static let maximumDepth = 64

    private let fd: Int32
    private let device: dev_t
    private let inode: ino_t
    /// The folder's path, for messages.
    public let path: String

    private init(fd: Int32, device: dev_t, inode: ino_t, path: String) {
        self.fd = fd
        self.device = device
        self.inode = inode
        self.path = path
    }

    deinit {
        close(fd)
    }

    /// Opens "/Library/Caches" below `root` one part at a time. Nil if a part is missing, is
    /// a link, or is not a folder.
    public static func open(_ path: String, below root: URL) -> SecureFolder? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let start = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard start >= 0 else { return nil }
        var st = stat()
        guard fstat(start, &st) == 0 else {
            close(start)
            return nil
        }
        var folder = SecureFolder(fd: start, device: st.st_dev, inode: st.st_ino, path: "")
        for part in parts {
            // /Library and /private/var are on the data volume while "/" is not, so the way
            // down to the folder may change volumes. Nothing below it may.
            guard let next = folder.subfolder(part, sameVolume: false) else { return nil }
            folder = next
        }
        return folder
    }

    /// A name that is one step down and nothing else.
    public static func isPlainName(_ name: String) -> Bool {
        // Byte by byte: a slash with a combining mark after it is another character to Swift
        // and still a slash to the system.
        !name.isEmpty && name != "." && name != ".." && !name.utf8.contains { $0 == 0x2F || $0 == 0 }
    }

    /// The folder `name` inside this one. Nil if it is a link, not a folder, or (unless
    /// allowed) on another volume.
    public func subfolder(_ name: String, sameVolume: Bool = true) -> SecureFolder? {
        guard Self.isPlainName(name) else { return nil }
        let next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard next >= 0 else { return nil }
        var st = stat()
        guard fstat(next, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, !sameVolume || st.st_dev == device else {
            close(next)
            return nil
        }
        return SecureFolder(fd: next, device: st.st_dev, inode: st.st_ino, path: path + "/" + name)
    }

    /// What the folder holds, hidden names included, in a fixed order.
    public func names() -> [String] {
        let copy = dup(fd)
        guard copy >= 0 else { return [] }
        guard let dir = fdopendir(copy) else {
            close(copy)
            return []
        }
        defer { closedir(dir) }
        rewinddir(dir)
        var out: [String] = []
        // The name is read where it lies. An entry is only as long as its name, so copying
        // the whole record out would read past its end.
        guard let nameOffset = MemoryLayout<dirent>.offset(of: \dirent.d_name) else { return [] }
        while let entry = readdir(dir) {
            let length = Int(entry.pointee.d_namlen)
            let bytes = UnsafeRawBufferPointer(start: UnsafeRawPointer(entry).advanced(by: nameOffset), count: length)
            // A name that is not text cannot be asked for again by name, so it is left out
            // and what it names is left alone.
            guard let name = String(validating: bytes, as: UTF8.self), Self.isPlainName(name) else { continue }
            out.append(name)
        }
        return out.sorted()
    }

    // MARK: - Moving an app to a user's Trash

    /// The volume the folder is on.
    public var volume: dev_t { device }

    /// Whether the folder itself belongs to this account.
    public func isOwned(by owner: UInt32) -> Bool {
        var st = stat()
        return fstat(fd, &st) == 0 && st.st_uid == owner
    }

    /// Makes an empty folder only its maker can enter, and opens it. Nil if the name is taken
    /// or it cannot be made.
    public func makePrivateFolder(_ name: String) -> SecureFolder? {
        guard Self.isPlainName(name), mkdirat(fd, name, 0o700) == 0 else { return nil }
        return subfolder(name)
    }

    /// Removes an empty folder. False if it is not empty or not there.
    @discardableResult
    public func removeEmptyFolder(_ name: String) -> Bool {
        Self.isPlainName(name) && unlinkat(fd, name, AT_REMOVEDIR) == 0
    }

    /// Moves `name` into another open folder under a new name, on the same volume, and never
    /// over something that is there. Returns nil when it worked, else the system's error.
    public func move(_ name: String, to other: SecureFolder, as newName: String) -> Int32? {
        guard Self.isPlainName(name), Self.isPlainName(newName) else { return EINVAL }
        return renameatx_np(fd, name, other.fd, newName, UInt32(RENAME_EXCL)) == 0 ? nil : errno
    }

    /// Hands `name` and everything in it to an account. Links are handed over as links and
    /// never followed. A file that has another name elsewhere is left as it is: handing it
    /// over would hand over that other name too. Rights that let a program run as its owner
    /// or its group are taken away. Call this only inside a folder nobody else can enter.
    public func hand(_ name: String, to owner: UInt32, group: UInt32, depth: Int = 0) -> SecureTally {
        var tally = SecureTally()
        guard let st = status(of: name) else { return tally }
        let shown = path + "/" + name
        if Self.isFolder(st) {
            guard st.st_dev == device else {
                tally.fail("\(shown) is on another volume")
                return tally
            }
            guard depth < Self.maximumDepth, let folder = subfolder(name),
                  folder.inode == st.st_ino, folder.device == st.st_dev
            else {
                tally.fail("\(shown) could not be opened")
                return tally
            }
            for child in folder.names() {
                tally.add(folder.hand(child, to: owner, group: group, depth: depth + 1))
            }
        } else if Self.isFile(st), st.st_nlink > 1 {
            return tally
        }
        guard fchownat(fd, name, owner, group, AT_SYMLINK_NOFOLLOW) == 0 else {
            tally.fail("\(shown): \(String(cString: strerror(errno)))")
            return tally
        }
        if !Self.isLink(st), st.st_mode & (S_ISUID | S_ISGID) != 0 {
            _ = fchmodat(fd, name, st.st_mode & 0o1777, 0)
        }
        tally.items += 1
        return tally
    }

    /// What `name` is, without following it if it is a link. Nil if nothing is there.
    public func status(of name: String) -> stat? {
        guard Self.isPlainName(name) else { return nil }
        var st = stat()
        return fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 ? st : nil
    }

    public static func isFolder(_ st: stat) -> Bool { (st.st_mode & S_IFMT) == S_IFDIR }
    public static func isFile(_ st: stat) -> Bool { (st.st_mode & S_IFMT) == S_IFREG }
    public static func isLink(_ st: stat) -> Bool { (st.st_mode & S_IFMT) == S_IFLNK }

    /// Whether nobody but `owner` (and root) can change what `st` describes.
    public static func isWritable(_ st: stat, onlyBy owner: UInt32) -> Bool {
        st.st_uid == owner && st.st_mode & (S_IWGRP | S_IWOTH) == 0
    }

    /// Whether nobody but `owner` (and root) can add, remove or swap things in this folder.
    public func isWritable(onlyBy owner: UInt32) -> Bool {
        var st = stat()
        return fstat(fd, &st) == 0 && Self.isWritable(st, onlyBy: owner)
    }

    /// What the file `name` holds. Nil if it is a link, not a plain file, or larger than
    /// `limit` bytes.
    public func contents(of name: String, limit: Int) -> Data? {
        guard Self.isPlainName(name) else { return nil }
        // Without O_NONBLOCK, opening a named pipe would wait for someone to write to it.
        let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        var st = stat()
        guard fstat(file, &st) == 0, Self.isFile(st), st.st_size <= limit else { return nil }
        return try? handle.read(upToCount: limit) ?? Data()
    }

    /// Removes the file `name`, if it is still the very file `seen` describes and has not
    /// been written to since. Anything else that has taken its name is left alone.
    public func removeFile(_ name: String, seen: stat) -> SecureTally {
        guard let st = status(of: name), Self.isFile(st), st.st_dev == seen.st_dev, st.st_ino == seen.st_ino,
              st.st_mtimespec.tv_sec == seen.st_mtimespec.tv_sec
        else { return SecureTally() }
        var tally = SecureTally()
        // Never removes a folder: that would take AT_REMOVEDIR.
        if unlinkat(fd, name, 0) == 0 {
            if st.st_nlink <= 1 { tally.bytes = Int64(st.st_blocks) * 512 }
            tally.items = 1
        } else {
            tally.fail("\(path)/\(name): \(String(cString: strerror(errno)))")
        }
        return tally
    }

    /// The space `name` takes: a file, or a folder with everything in it. A link counts as
    /// the link itself.
    public func measure(_ name: String, depth: Int = 0) -> SecureTally {
        var tally = SecureTally()
        guard let st = status(of: name) else { return tally }
        tally.bytes = Int64(st.st_blocks) * 512
        guard Self.isFolder(st) else {
            tally.items = 1
            return tally
        }
        guard depth < Self.maximumDepth, st.st_dev == device, let folder = subfolder(name) else { return tally }
        for child in folder.names() {
            tally.add(folder.measure(child, depth: depth + 1))
        }
        return tally
    }

    /// What the folder `name` holds, without the folder itself. Nothing if it is not a
    /// folder.
    public func measureContents(of name: String) -> SecureTally {
        var tally = SecureTally()
        guard let st = status(of: name), Self.isFolder(st), st.st_dev == device, let folder = subfolder(name) else {
            return tally
        }
        for child in folder.names() {
            tally.add(folder.measure(child, depth: 1))
        }
        return tally
    }

    /// Empties the folder `name` and keeps the folder itself, with its owner and its
    /// permissions. Nothing happens if it is not a folder.
    public func removeContents(of name: String) -> SecureTally {
        var tally = SecureTally()
        guard let st = status(of: name), Self.isFolder(st) else { return tally }
        let shown = path + "/" + name
        guard st.st_dev == device else {
            tally.fail("\(shown) is on another volume")
            return tally
        }
        guard let folder = subfolder(name) else {
            tally.fail("\(shown) could not be opened")
            return tally
        }
        // The folder that was opened must be the one that was looked at a moment ago.
        guard folder.inode == st.st_ino, folder.device == st.st_dev else {
            tally.fail("\(shown) changed while it was being emptied")
            return tally
        }
        for child in folder.names() {
            tally.add(folder.remove(child, depth: 1))
        }
        return tally
    }

    /// Removes `name`: a file, a link (the link, not what it points to), or a folder with
    /// everything in it. What cannot be removed is left and reported.
    public func remove(_ name: String, depth: Int = 0) -> SecureTally {
        var tally = SecureTally()
        guard let st = status(of: name) else { return tally }
        let shown = path + "/" + name
        let size = Int64(st.st_blocks) * 512

        guard Self.isFolder(st) else {
            if unlinkat(fd, name, 0) == 0 {
                // A file with other names elsewhere keeps its space.
                if st.st_nlink <= 1 { tally.bytes = size }
                tally.items = 1
            } else {
                tally.fail("\(shown): \(String(cString: strerror(errno)))")
            }
            return tally
        }

        guard st.st_dev == device else {
            tally.fail("\(shown) is on another volume")
            return tally
        }
        guard depth < Self.maximumDepth else {
            tally.fail("\(shown) is nested too deep")
            return tally
        }
        guard let folder = subfolder(name) else {
            tally.fail("\(shown) could not be opened")
            return tally
        }
        // The folder that was opened must be the one that was looked at a moment ago.
        guard folder.inode == st.st_ino, folder.device == st.st_dev else {
            tally.fail("\(shown) changed while it was being removed")
            return tally
        }
        for child in folder.names() {
            tally.add(folder.remove(child, depth: depth + 1))
        }
        if unlinkat(fd, name, AT_REMOVEDIR) == 0 {
            tally.bytes += size
        } else if tally.failures.isEmpty {
            tally.fail("\(shown): \(String(cString: strerror(errno)))")
        }
        return tally
    }
}
