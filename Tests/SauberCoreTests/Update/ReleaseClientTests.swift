import Foundation
import Testing
@testable import SauberCore

/// Looking up the newest release in a private repository.
@Suite struct ReleaseClientTests {
    private let github = FakeGitHub()
    private let release = SignedRelease()

    private func client(token: String?) -> ReleaseClient {
        ReleaseClient(transport: github, token: { token })
    }

    @Test func readsTheLatestReleaseWithAToken() async throws {
        try release.publish(on: github)
        let latest = try await client(token: "ghp_token").latest()
        #expect(latest.version == "1.5.0")
        let request = try #require(github.asked.first)
        #expect(request.url.absoluteString == SignedRelease.latest)
        #expect(request.url.scheme == "https")
        #expect(request.token == "ghp_token")
        #expect(request.accept == "application/vnd.github+json")
        #expect(request.limit == Int64(Release.maximumBytes))
        #expect(request.timeout <= 30)
    }

    @Test func aPrivateRepositoryWithoutATokenNeedsOne() async {
        // GitHub answers 404 for a private repository to anyone who is not signed in.
        await #expect(throws: UpdateError.needsToken) { try await client(token: nil).latest() }
        #expect(github.asked.count == 1, "without a token there is nothing more to ask")
        #expect(UpdateError.needsToken.wantsToken)
    }

    @Test func aTokenThatSeesTheRepositoryMeansNoReleaseYet() async {
        github.serve(SignedRelease.repository, Data("{}".utf8))
        await #expect(throws: UpdateError.noReleases) { try await client(token: "ghp_token").latest() }
        #expect(!UpdateError.noReleases.wantsToken)
    }

    @Test func aTokenThatCannotSeeTheRepositorySaysSo() async {
        await #expect(throws: UpdateError.tokenCannotSeeRepository) { try await client(token: "ghp_other").latest() }
        #expect(UpdateError.tokenCannotSeeRepository.wantsToken)
    }

    @Test func aRefusedTokenSaysSo() async {
        github.serve(SignedRelease.latest, status: 401)
        await #expect(throws: UpdateError.tokenRefused) { try await client(token: "ghp_expired").latest() }
    }

    @Test func otherAnswersAreReportedAsTheyAre() async {
        github.serve(SignedRelease.latest, status: 403, Data(#"{"message":"API rate limit exceeded for user."}"#.utf8))
        await #expect(throws: UpdateError.github(403)) { try await client(token: "ghp_token").latest() }
        github.setOffline(true)
        await #expect(throws: UpdateError.self) { try await client(token: "ghp_token").latest() }
    }

    @Test func aTokenWithoutThePermissionIsNotARateLimit() async {
        github.serve(SignedRelease.latest, status: 403, Data(#"{"message":"Resource not accessible by personal access token"}"#.utf8))
        await #expect(throws: UpdateError.tokenCannotSeeRepository) { try await client(token: "github_pat_x").latest() }
        await #expect(throws: UpdateError.github(403)) { try await client(token: nil).latest() }
    }

    @Test func releaseFilesComeThroughTheAPIWithTheToken() async throws {
        try release.publish(on: github)
        let client = client(token: "ghp_token")
        let latest = try await client.latest()
        let list = try #require(latest.asset(UpdateAssets.checksums))
        let data = try await client.data(of: list, limit: 1 << 20)
        #expect(data == release.checksums)
        let request = try #require(github.asked.last)
        #expect(request.url.absoluteString == release.address(2))
        #expect(request.accept == "application/octet-stream")
        #expect(request.token == "ghp_token")
    }

    @Test func aFileNotOnTheAPIHostNeverGetsTheToken() async throws {
        github.serve("https://github.com/dl/checksums.txt", Data("x".utf8))
        let asset = ReleaseAsset(name: "checksums.txt", apiURL: "https://evil.example/assets/2", downloadURL: "https://github.com/dl/checksums.txt")
        _ = try await client(token: "ghp_token").data(of: asset, limit: 100)
        let request = try #require(github.asked.last)
        #expect(request.url.host == "github.com")
        #expect(request.token == nil)
    }

    @Test func plainHTTPIsRefused() async {
        let asset = ReleaseAsset(name: "checksums.txt", apiURL: "http://api.github.com/assets/2", downloadURL: "http://github.com/dl/checksums.txt")
        await #expect(throws: UpdateError.self) { try await client(token: nil).data(of: asset, limit: 100) }
        #expect(github.asked.isEmpty, "nothing is requested over plain HTTP")
    }

    @Test func filesLargerThanTheLimitAreRefused() async throws {
        try release.publish(on: github)
        let client = client(token: "ghp_token")
        let latest = try await client.latest()
        let list = try #require(latest.asset(UpdateAssets.checksums))
        await #expect(throws: UpdateError.self) { try await client.data(of: list, limit: 8) }

        let folder = try TempFolder()
        var image = try #require(latest.diskImage)
        image.bytes = 400 << 20
        let before = github.asked.count
        await #expect(throws: UpdateError.tooLarge(image.name)) {
            try await client.download(image, to: folder.url.appendingPathComponent("image.dmg"), limit: 300 << 20) { _ in }
        }
        #expect(github.asked.count == before, "a file that says it is too large is not even requested")
    }

    @Test func theRealTransportRefusesPlainHTTPBeforeConnecting() async {
        let transport = URLSessionTransport()
        let request = UpdateRequest(
            url: URL(string: "http://api.github.com/repos/x/y")!, accept: "application/json", limit: 10, timeout: 5)
        await #expect(throws: UpdateError.notHTTPS("http://api.github.com/repos/x/y")) {
            try await transport.fetch(request)
        }
    }
}

/// Where the token comes from.
@Suite struct GitHubTokenTests {
    @Test func theStoredTokenComesFirst() async throws {
        let folder = try TempFolder()
        let context = AppContext.fixture(home: folder.home)
        let found = await GitHubToken(store: MemoryTokenStore("ghp_stored"), env: context.env).find()
        #expect(found?.token == "ghp_stored")
        #expect(found?.origin == .keychain)
    }

    @Test func withoutAStoredTokenTheGitHubToolIsAsked() async throws {
        let folder = try TempFolder()
        let bin = folder.url.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let gh = bin.appendingPathComponent("gh")
        // A stand-in for the GitHub tool, signed in to a company's own server too. Like the
        // real one it answers with that server's token unless a host is named.
        try Data("""
            #!/bin/sh
            [ "$1 $2" = "auth token" ] || exit 2
            [ "$3 $4" = "--hostname github.com" ] && echo ghp_from_the_tool || echo ghp_of_the_company
            """.utf8).write(to: gh)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gh.path)

        let context = AppContext.fixture(home: folder.home, tools: [bin])
        let found = await GitHubToken(store: MemoryTokenStore(), env: context.env).find()
        #expect(found?.token == "ghp_from_the_tool")
        #expect(found?.origin == .githubCLI)
    }

    @Test func noTokenAnywhereIsNil() async throws {
        let folder = try TempFolder()
        let context = AppContext.fixture(home: folder.home)
        #expect(await GitHubToken(store: MemoryTokenStore(), env: context.env).find() == nil)
    }

    @Test func theDemoNeverLooksForOne() async {
        let found = await GitHubToken(store: MemoryTokenStore("ghp_stored"), env: .demo()).find()
        #expect(found == nil)
    }

    @Test func storingATokenChecksItFirst() throws {
        let folder = try TempFolder()
        let store = MemoryTokenStore()
        let updater = Updater(context: .fixture(home: folder.home), parts: UpdateParts(transport: FakeGitHub(), tokens: store))
        #expect(!updater.hasStoredToken)
        #expect(throws: UpdateError.notAToken) { try updater.storeToken("two words") }
        #expect(store.read() == nil)
        try updater.storeToken("  ghp_pasted \n")
        #expect(store.read() == "ghp_pasted")
        #expect(updater.hasStoredToken)
        try updater.removeToken()
        #expect(store.read() == nil)
    }

    @Test func anUpdaterOutsideTheRealMacReachesNothingReal() async throws {
        let folder = try TempFolder()
        let parts = UpdateParts.standard(for: .fixture(home: folder.home))
        #expect(parts.transport is NoNetwork)
        #expect(parts.tokens is MemoryTokenStore)
        #expect(parts.bundle == nil)
        #expect(UpdateParts.standard(for: .demo()).transport is NoNetwork)
        await #expect(throws: UpdateError.self) { try await Updater(context: .fixture(home: folder.home)).checkNow() }
    }
}
