import Foundation

/// Reads releases and their files from GitHub.
public struct ReleaseClient: Sendable {
    public static let api = "https://api.github.com"

    /// "owner/name"
    public var repository: String
    public var transport: any UpdateTransport
    /// The token requests carry, looked up when a request is made. Nil for none.
    public var token: @Sendable () async -> String?

    public init(
        repository: String = AppInfo.repository, transport: any UpdateTransport,
        token: @escaping @Sendable () async -> String? = { nil }
    ) {
        self.repository = repository
        self.transport = transport
        self.token = token
    }

    /// The newest published release.
    ///
    /// GitHub answers 404 both for "no release yet" and for "you may not see this
    /// repository". With no token, a 404 from a private repository means a token is
    /// needed. With one, a second look at the repository itself tells the two apart.
    public func latest() async throws -> Release {
        let token = await token()
        let response = try await get("/repos/\(repository)/releases/latest", token: token)
        switch response.status {
        case 200:
            return try Release.decode(response.body)
        case 401:
            throw UpdateError.tokenRefused
        case 403 where token != nil && !Self.isRateLimit(response.body):
            throw UpdateError.tokenCannotSeeRepository
        case 404:
            guard let token else { throw UpdateError.needsToken }
            let repo = try await get("/repos/\(repository)", token: token)
            switch repo.status {
            case 200: throw UpdateError.noReleases
            case 401: throw UpdateError.tokenRefused
            case 403, 404: throw UpdateError.tokenCannotSeeRepository
            default: throw UpdateError.github(repo.status)
            }
        default:
            throw UpdateError.github(response.status)
        }
    }

    /// A small release file, read into memory.
    public func data(of asset: ReleaseAsset, limit: Int64) async throws -> Data {
        let request = try await request(for: asset, limit: limit, timeout: 60)
        let response = try await transport.fetch(request)
        try Self.check(response.status, token: request.token)
        return response.body
    }

    /// A large release file, written to `file`.
    public func download(
        _ asset: ReleaseAsset, to file: URL, limit: Int64, progress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        guard asset.bytes <= limit else { throw UpdateError.tooLarge(asset.name) }
        let request = try await request(for: asset, limit: limit, timeout: 600)
        let status = try await transport.download(request, to: file, progress: progress)
        try Self.check(status, token: request.token)
    }

    /// GitHub answers 403 both for "too many requests" and for a token that lacks the
    /// permission; only the message tells which.
    private static func isRateLimit(_ body: Data) -> Bool {
        String(decoding: body, as: UTF8.self).localizedCaseInsensitiveContains("rate limit")
    }

    private func get(_ path: String, token: String?) async throws -> UpdateResponse {
        guard let url = URL(string: Self.api + path) else { throw UpdateError.unreadableRelease(L("bad address")) }
        return try await transport.fetch(UpdateRequest(
            url: url, accept: "application/vnd.github+json", token: token, limit: Int64(Release.maximumBytes), timeout: 20))
    }

    /// Where a release file is fetched from. Through GitHub's API when the release names
    /// that address, since it is the one that works for a private repository; else the
    /// public download address, which never gets the token.
    private func request(for asset: ReleaseAsset, limit: Int64, timeout: TimeInterval) async throws -> UpdateRequest {
        if let url = URL(string: asset.apiURL), url.scheme == "https", url.host == URLSessionTransport.tokenHost {
            return UpdateRequest(url: url, accept: "application/octet-stream", token: await token(), limit: limit, timeout: timeout)
        }
        if let url = URL(string: asset.downloadURL), url.scheme == "https" {
            return UpdateRequest(url: url, accept: "application/octet-stream", token: nil, limit: limit, timeout: timeout)
        }
        throw UpdateError.notHTTPS(asset.apiURL.isEmpty ? asset.downloadURL : asset.apiURL)
    }

    private static func check(_ status: Int, token: String?) throws {
        switch status {
        case 200: return
        case 401: throw UpdateError.tokenRefused
        case 404: throw token == nil ? UpdateError.needsToken : UpdateError.tokenCannotSeeRepository
        default: throw UpdateError.github(status)
        }
    }
}
