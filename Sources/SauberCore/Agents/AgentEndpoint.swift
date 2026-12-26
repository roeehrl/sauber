import Darwin
import Foundation
import Security

/// Where a running Sauber listens for agents, and what it takes to be let in.
///
/// `sauber mcp`, which an agent's client starts, and the app meet in one folder that only the
/// user can open. It holds the socket and a note with the secret of this launch. No note
/// means that no Sauber is listening.
public struct AgentEndpoint: Sendable {
    /// What relay and app speak. Goes up when they can no longer understand each other.
    public static let wireVersion = 1

    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public init(paths: AppPaths) {
        self.init(folder: paths.support.appendingPathComponent("agents"))
    }

    public var socket: URL { folder.appendingPathComponent("sauber.sock") }
    var noteFile: URL { folder.appendingPathComponent("endpoint.json") }
    var catalogueFile: URL { folder.appendingPathComponent("catalogue.json") }
    /// One line per call an agent made.
    public var log: URL { folder.appendingPathComponent("calls.jsonl") }

    /// What the app writes down when it starts to listen.
    public struct Note: Codable, Sendable, Equatable {
        public var wire: Int
        public var version: String
        public var pid: Int32
        public var secret: String

        public init(wire: Int = AgentEndpoint.wireVersion, version: String = AppInfo.version, pid: Int32 = getpid(), secret: String) {
            self.wire = wire
            self.version = version
            self.pid = pid
            self.secret = secret
        }
    }

    // MARK: - The app's side

    /// Makes the folder, or makes sure that an existing one is the user's own and closed to
    /// everybody else.
    public func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else {
            throw AgentLinkError(L("The folder for agents at \(folder.path) is not yours"))
        }
        if info.st_mode & 0o077 != 0 { chmod(folder.path, 0o700) }
    }

    public func write(_ note: Note) throws {
        let data = try JSONEncoder().encode(note)
        // Made with its permissions, not given them afterwards.
        let staged = folder.appendingPathComponent("endpoint-\(note.pid).tmp")
        unlink(staged.path)
        let file = open(staged.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard file >= 0 else { throw AgentLinkError(L("The note for agents could not be written: \(errnoText())")) }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
        guard rename(staged.path, noteFile.path) == 0 else {
            throw AgentLinkError(L("The note for agents could not be written: \(errnoText())"))
        }
    }

    /// Writes down how Sauber introduces itself, for relays that start while it is closed.
    public func write(_ catalogue: AgentCatalogue) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(catalogue).write(to: catalogueFile, options: .atomic)
    }

    /// Takes the note and the socket away again, if they are this process's own.
    public func clear(pid: Int32 = getpid()) {
        guard let note = read(), note.pid == pid else { return }
        unlink(noteFile.path)
        unlink(socket.path)
    }

    // MARK: - The relay's side

    /// The note of the Sauber that is running, or nil. A note left behind by one that is
    /// gone does not count.
    public func read() -> Note? {
        guard let data = try? Data(contentsOf: noteFile), let note = try? JSONDecoder().decode(Note.self, from: data)
        else { return nil }
        guard note.pid > 0, kill(note.pid, 0) == 0 || errno == EPERM else { return nil }
        return note
    }

    /// How this version of Sauber introduces itself, if it ever listened.
    public func readCatalogue() -> AgentCatalogue? {
        guard let data = try? Data(contentsOf: catalogueFile),
              let catalogue = try? JSONDecoder().decode(AgentCatalogue.self, from: data), catalogue.version == AppInfo.version
        else { return nil }
        return catalogue
    }

    /// 256 random bits.
    public static func newSecret() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw AgentLinkError(L("macOS gave no random numbers for the secret"))
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Compares two secrets in the same time whether they differ early or late.
    public static func same(_ a: String, _ b: String) -> Bool {
        let a = Array(a.utf8), b = Array(b.utf8)
        guard a.count == b.count, !a.isEmpty else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// Something that went wrong between an agent's client and Sauber, as a sentence.
public struct AgentLinkError: Error, Sendable, Equatable, CustomStringConvertible {
    public var description: String
    public init(_ description: String) { self.description = description }
}

func errnoText() -> String { String(cString: strerror(errno)) }

/// Whether an organisation that manages this Mac allows agents. A configuration profile for
/// `io.github.roeehrl.sauber` with `AllowAgents` false turns the server off, whatever the
/// user's switch says.
public enum AgentPolicy {
    public static let key = "AllowAgents"

    public static var isForbidden: Bool {
        let domain = AppInfo.bundleID as CFString
        guard CFPreferencesAppValueIsForced(key as CFString, domain) else { return false }
        return (CFPreferencesCopyAppValue(key as CFString, domain) as? Bool) == false
    }
}
