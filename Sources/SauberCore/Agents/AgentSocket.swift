import Darwin
import Foundation
import Security
import Synchronization

/// One end of a connection that carries JSON, one value per line.
///
/// Reading happens on a thread of its own and writing under a lock, so neither holds up
/// anything else.
public final class AgentConnection: Sendable {
    /// The longest line that is taken. No call to Sauber comes near it.
    public static let longestLine = 4 << 20

    private struct State {
        var isOpen = true
        /// The reading thread runs. It closes the descriptors when it ends, so that it never
        /// reads from a number that has been given to another file.
        var isReading = false
    }

    private let input: Int32
    private let output: Int32
    private let state = Mutex(State())
    private let writing = Mutex(())
    /// Where `post` writes, so that a peer that does not read never holds up the caller.
    private let queue = DispatchQueue(label: "agent connection")
    /// The lines the other end sends. Ends when it hangs up.
    public let lines: AsyncStream<Data>
    private let feed: AsyncStream<Data>.Continuation

    /// Takes over the descriptors and closes them at the end. They may be the same one.
    public init(input: Int32, output: Int32) {
        self.input = input
        self.output = output
        (lines, feed) = AsyncStream.makeStream()
        var on: Int32 = 1
        // A peer that has gone must be an error to handle, not a signal that ends the app.
        setsockopt(output, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Starts to read. Lines that arrive before anyone listens are kept.
    public func start() {
        let starts = state.withLock { state in
            guard state.isOpen, !state.isReading else { return false }
            state.isReading = true
            return true
        }
        guard starts else { return }
        let thread = Thread { [self] in
            readLines()
            closeDescriptors()
        }
        thread.name = "agent connection"
        thread.start()
    }

    private func readLines() {
        var waiting = Data()
        var chunk = [UInt8](repeating: 0, count: 64 << 10)
        reading: while true {
            let count = read(input, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            waiting.append(contentsOf: chunk[0..<count])
            while let end = waiting.firstIndex(of: 0x0A) {
                let line = waiting[waiting.startIndex..<end]
                if !line.allSatisfy({ $0 == 0x20 || $0 == 0x0D || $0 == 0x09 }) { feed.yield(Data(line)) }
                waiting = Data(waiting[waiting.index(after: end)...])
            }
            if waiting.count > Self.longestLine { break reading }
        }
        close()
    }

    /// Sends one value. False when the other end is gone.
    @discardableResult
    public func send(_ value: JSON) -> Bool { send(line: value.data) }

    /// Sends one value without waiting for the other end to take it.
    public func post(_ value: JSON) {
        queue.async { [self] in _ = send(value) }
    }

    /// Sends one value and hangs up once it is out.
    public func postAndClose(_ value: JSON) {
        queue.async { [self] in
            send(value)
            close()
        }
    }

    /// Sends one line as it is.
    @discardableResult
    public func send(line: Data) -> Bool {
        writing.withLock { _ in
            guard state.withLock({ $0.isOpen }) else { return false }
            var out = line
            out.append(0x0A)
            return out.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let count = write(output, bytes.baseAddress! + sent, bytes.count - sent)
                    if count < 0, errno == EINTR { continue }
                    guard count > 0 else { return false }
                    sent += count
                }
                return true
            }
        }
    }

    /// Hangs up. A read that is waiting ends.
    public func close() {
        let (first, isReading) = state.withLock { state in
            defer { state.isOpen = false }
            return (state.isOpen, state.isReading)
        }
        guard first else { return }
        feed.finish()
        shutdown(input, SHUT_RDWR)
        if output != input { shutdown(output, SHUT_RDWR) }
        if !isReading { closeDescriptors() }
    }

    private func closeDescriptors() {
        // Not while a line is being written.
        writing.withLock { _ in
            Darwin.close(input)
            if output != input { Darwin.close(output) }
        }
    }

    // MARK: - Who is at the other end

    /// The user and the process at the other end, as macOS reports them.
    public var peer: (user: uid_t, pid: pid_t)? {
        var user = uid_t.max, group = gid_t.max
        guard getpeereid(input, &user, &group) == 0 else { return nil }
        var pid = pid_t(0)
        var size = socklen_t(MemoryLayout<pid_t>.size)
        _ = getsockopt(input, SOL_LOCAL, LOCAL_PEERPID, &pid, &size)
        return (user, pid)
    }

    /// Checks that the other end runs as this user and, when this program is signed by a
    /// developer team, that it is a part of Sauber signed by the same team. Without a team
    /// (a build signed ad hoc) there is nothing to compare, and the user and the secret must do.
    public func checkPeer(requirement: String? = HelperSigning.callerRequirement()) throws {
        guard let peer, peer.user == getuid() else { throw AgentLinkError("The other end belongs to another user") }
        guard let requirement else { return }
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(input, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0 else {
            throw AgentLinkError("macOS did not say who is at the other end")
        }
        let proof = withUnsafeBytes(of: token) { Data($0) }
        var code: SecCode?
        var rule: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: proof] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess,
              SecCodeCheckValidity(code, [], rule) == errSecSuccess
        else { throw AgentLinkError("The other end is not a part of this Sauber") }
    }
}

/// The app's ear: a Unix socket in the agents' folder. There is no network port.
public final class AgentListener: Sendable {
    private let source: any DispatchSourceRead
    public let connections: AsyncStream<AgentConnection>
    private let feed: AsyncStream<AgentConnection>.Continuation

    public init(at url: URL) throws {
        var address = try Self.address(url)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw AgentLinkError("No socket: \(errnoText())") }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        // Left by a Sauber that is gone.
        unlink(url.path)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(url.path, 0o600) == 0, listen(descriptor, 16) == 0 else {
            let why = errnoText()
            Darwin.close(descriptor)
            throw AgentLinkError(L("Sauber cannot listen at \(url.path): \(why)"))
        }
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        let (stream, feed) = AsyncStream.makeStream(of: AgentConnection.self)
        connections = stream
        self.feed = feed
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: DispatchQueue(label: "agent listener"))
        source.setEventHandler {
            while true {
                let peer = accept(descriptor, nil, nil)
                guard peer >= 0 else { break }
                _ = fcntl(peer, F_SETFD, FD_CLOEXEC)
                // It inherits "do not wait" from the listener. Its reader has a thread to wait on.
                _ = fcntl(peer, F_SETFL, 0)
                feed.yield(AgentConnection(input: peer, output: peer))
            }
        }
        source.setCancelHandler {
            Darwin.close(descriptor)
            feed.finish()
        }
    }

    public func start() { source.activate() }

    public func close() { source.cancel() }

    /// Connects to a Sauber that listens at `url`.
    public static func connect(to url: URL) throws -> AgentConnection {
        var address = try Self.address(url)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw AgentLinkError("No socket: \(errnoText())") }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            let why = errnoText()
            Darwin.close(descriptor)
            throw AgentLinkError("Sauber does not answer: \(why)")
        }
        return AgentConnection(input: descriptor, output: descriptor)
    }

    private static func address(_ url: URL) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(url.path.utf8)
        let room = MemoryLayout.size(ofValue: address.sun_path)
        guard path.count < room else {
            throw AgentLinkError(L("The path of the agents' folder is too long for a socket: \(url.path)"))
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        return address
    }
}
