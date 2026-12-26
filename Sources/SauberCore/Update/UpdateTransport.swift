import Foundation

/// One request to GitHub.
public struct UpdateRequest: Sendable {
    public var url: URL
    /// The kind of answer asked for: GitHub's JSON, or a file's bytes.
    public var accept: String
    /// A read-only GitHub token, or nil for a request that is not signed in.
    public var token: String?
    /// The largest answer that is read, in bytes. A longer one is refused.
    public var limit: Int64
    /// How long the whole request may take, in seconds.
    public var timeout: TimeInterval

    public init(url: URL, accept: String, token: String? = nil, limit: Int64, timeout: TimeInterval) {
        self.url = url
        self.accept = accept
        self.token = token
        self.limit = limit
        self.timeout = timeout
    }
}

public struct UpdateResponse: Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data = Data()) {
        self.status = status
        self.body = body
    }
}

/// How the updater reaches the network. The real one is `URLSessionTransport`; tests hand
/// in one that answers from fixtures.
public protocol UpdateTransport: Sendable {
    /// Fetches a small answer into memory.
    func fetch(_ request: UpdateRequest) async throws -> UpdateResponse
    /// Streams a file to `file`, calling `progress` with the bytes written so far, and
    /// returns the HTTP status. Nothing is written unless the status is 200.
    func download(_ request: UpdateRequest, to file: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> Int
}

/// The network, through URLSession: HTTPS only, no cookies, no cache, a size limit on
/// every answer and a time limit on every request.
public struct URLSessionTransport: UpdateTransport {
    /// The only host a token is ever sent to.
    public static let tokenHost = "api.github.com"

    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
    }

    public func fetch(_ request: UpdateRequest) async throws -> UpdateResponse {
        try await limited(request) {
            let (bytes, response) = try await open(request)
            guard response.expectedContentLength <= request.limit else { throw UpdateError.tooLarge(name(request)) }
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if Int64(body.count) > request.limit { throw UpdateError.tooLarge(name(request)) }
            }
            return UpdateResponse(status: response.statusCode, body: body)
        }
    }

    public func download(
        _ request: UpdateRequest, to file: URL, progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int {
        try await limited(request) {
            let (bytes, response) = try await open(request)
            guard response.statusCode == 200 else { return response.statusCode }
            guard response.expectedContentLength <= request.limit else { throw UpdateError.tooLarge(name(request)) }
            guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw UpdateError.copyFailed(L("cannot write \(file.lastPathComponent)"))
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            var chunk = [UInt8]()
            chunk.reserveCapacity(Self.chunkBytes)
            var written: Int64 = 0
            for try await byte in bytes {
                chunk.append(byte)
                guard chunk.count >= Self.chunkBytes else { continue }
                written += Int64(chunk.count)
                guard written <= request.limit else { throw UpdateError.tooLarge(name(request)) }
                try handle.write(contentsOf: chunk)
                chunk.removeAll(keepingCapacity: true)
                progress(written)
            }
            written += Int64(chunk.count)
            guard written <= request.limit else { throw UpdateError.tooLarge(name(request)) }
            try handle.write(contentsOf: chunk)
            progress(written)
            return 200
        }
    }

    private static let chunkBytes = 64 << 10

    private func name(_ request: UpdateRequest) -> String {
        request.url.lastPathComponent.isEmpty ? L("The download") : request.url.lastPathComponent
    }

    /// Starts the request and returns its headers and a stream of its body.
    private func open(_ request: UpdateRequest) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        guard request.url.scheme == "https", let host = request.url.host else {
            throw UpdateError.notHTTPS(request.url.absoluteString)
        }
        var r = URLRequest(url: request.url)
        r.httpMethod = "GET"
        r.setValue(request.accept, forHTTPHeaderField: "Accept")
        r.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        r.setValue("\(AppInfo.name)/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        if let token = request.token, host == Self.tokenHost {
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (bytes, response) = try await session.bytes(for: r, delegate: RedirectGuard())
            guard let http = response as? HTTPURLResponse else {
                throw UpdateError.unreadableRelease(L("the answer is not HTTP"))
            }
            return (bytes, http)
        } catch let error as URLError {
            throw Self.plain(error)
        }
    }

    /// A network failure in the updater's own words. A request that was stopped on purpose
    /// stays a cancellation.
    private static func plain(_ error: URLError) -> any Error {
        error.code == .cancelled ? CancellationError() : UpdateError.offline(error.localizedDescription)
    }

    /// Runs `work`, and gives up with "offline" when it takes longer than the request allows.
    private func limited<T: Sendable>(_ request: UpdateRequest, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                do {
                    return try await work()
                } catch let error as URLError {
                    throw Self.plain(error)
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(request.timeout))
                throw UpdateError.offline(L("no answer after \(Int(request.timeout)) seconds"))
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }
}

/// Watches the redirects of a request: every hop must be HTTPS, and the token is dropped
/// as soon as a hop leaves the host it was meant for. GitHub answers a request for a
/// release file with a redirect to its file store, which must not see the token.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let url = request.url, url.scheme == "https" else { return nil }
        var next = request
        if url.host != URLSessionTransport.tokenHost {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        return next
    }
}
