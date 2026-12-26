import Foundation
import Synchronization
import Testing
@testable import SauberCore

/// A clock the test moves: sleeping only advances it.
private final class ManualClock: Sendable {
    private let time = Mutex(Date(timeIntervalSince1970: 1_800_000_000))

    var now: Date { time.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { time.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

/// Stands in for VirusTotal: answers from a table and notes when it was asked.
private final class StubFetcher: VirusTotalFetching {
    let clock: ManualClock
    let answers: [String: VirusTotalResponse]
    let asked = ValueLog<(hash: String, key: String, at: Date)>()

    init(clock: ManualClock, answers: [String: VirusTotalResponse] = [:]) {
        self.clock = clock
        self.answers = answers
    }

    func report(sha256: String, apiKey: String) async throws -> VirusTotalResponse {
        asked.add((sha256, apiKey, clock.now))
        return answers[sha256] ?? VirusTotalResponse(status: 404, body: Data())
    }
}

@Suite struct VirusTotalTests {
    private func hash(_ n: Int) -> String { String(format: "%064x", n) }

    private func stats(malicious: Int, suspicious: Int = 0, undetected: Int, harmless: Int = 0) -> VirusTotalResponse {
        let json = """
        {"data":{"id":"x","type":"file","attributes":{"last_analysis_stats":{"malicious":\(malicious),"suspicious":\(suspicious),\
        "undetected":\(undetected),"harmless":\(harmless),"timeout":0,"confirmed-timeout":0,"failure":1,"type-unsupported":9}}}}
        """
        return VirusTotalResponse(status: 200, body: Data(json.utf8))
    }

    @Test func readsVirusTotalsAnswer() {
        let bad = VirusTotalClient.verdict(from: stats(malicious: 41, suspicious: 2, undetected: 27))
        #expect(bad.kind == .malicious)
        #expect(bad.note == "Flagged as malicious by 41 of 70 scanners on VirusTotal")
        #expect(bad.tone == .red)

        let odd = VirusTotalClient.verdict(from: stats(malicious: 0, suspicious: 2, undetected: 60, harmless: 8))
        #expect(odd.kind == .suspicious)
        #expect(odd.tone == .amber)

        let clean = VirusTotalClient.verdict(from: stats(malicious: 0, undetected: 68, harmless: 2))
        #expect(clean.kind == .clean)
        #expect(clean.note == "Not flagged by any of 70 scanners on VirusTotal")

        #expect(VirusTotalClient.verdict(from: VirusTotalResponse(status: 404, body: Data())).kind == .unknown)
        #expect(VirusTotalClient.verdict(from: VirusTotalResponse(status: 401, body: Data())).note == "VirusTotal did not accept the API key")
        #expect(VirusTotalClient.verdict(from: VirusTotalResponse(status: 429, body: Data())).kind == .failed)
        #expect(VirusTotalClient.verdict(from: VirusTotalResponse(status: 200, body: Data("oops".utf8))).kind == .failed)
    }

    @Test func staysUnderFourLookupsAMinute() async {
        let clock = ManualClock()
        let fetcher = StubFetcher(clock: clock)
        let client = VirusTotalClient(apiKey: "test-key", fetcher: fetcher, now: { clock.now }, sleep: { clock.advance($0) })

        for n in 1...10 { _ = await client.lookup(sha256: hash(n)) }

        let times = fetcher.asked.values.map(\.at)
        #expect(times.count == 10)
        // In any minute there are at most four requests.
        for (i, start) in times.enumerated() {
            let inWindow = times[i...].filter { $0.timeIntervalSince(start) < 60 }.count
            #expect(inWindow <= VirusTotalClient.requestsPerMinute)
        }
        // Ten lookups need two waits of a minute.
        #expect(clock.now.timeIntervalSince(Date(timeIntervalSince1970: 1_800_000_000)) >= 120)
        // The first four went out at once.
        #expect(times[3] == times[0])
        #expect(fetcher.asked.values.allSatisfy { $0.key == "test-key" })
    }

    @Test func asksOnlyOnceAboutTheSameFile() async {
        let clock = ManualClock()
        let fetcher = StubFetcher(clock: clock, answers: [hash(7): stats(malicious: 3, undetected: 60)])
        let client = VirusTotalClient(apiKey: "k", fetcher: fetcher, now: { clock.now }, sleep: { clock.advance($0) })
        let first = await client.lookup(sha256: hash(7).uppercased())
        let second = await client.lookup(sha256: hash(7))
        #expect(first == second)
        #expect(first.kind == .malicious)
        #expect(fetcher.asked.values.count == 1)
    }

    @Test func sendsNothingButAHash() async throws {
        let clock = ManualClock()
        let fetcher = StubFetcher(clock: clock)
        let client = VirusTotalClient(apiKey: "k", fetcher: fetcher, now: { clock.now }, sleep: { clock.advance($0) })

        let refused = await client.lookup(sha256: "../../users/someone/secret.txt")
        #expect(refused.kind == .failed)
        #expect(fetcher.asked.values.isEmpty)

        // A file is hashed here and only its hash is asked about.
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let file = try fx.write("~/Downloads/sample.bin", "abc")
        let verdict = await client.lookup(file: file)
        #expect(verdict.kind == .unknown)
        #expect(fetcher.asked.values.map(\.hash) == ["ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"])
        #expect(fx.exists("~/Downloads/sample.bin"))

        let gone = await client.lookup(file: fx.url("~/Downloads/missing.bin"))
        #expect(gone.kind == .failed)
        #expect(fetcher.asked.values.count == 1)
    }

    @Test func hashesTheProgramInsideAnApp() throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try fx.write("/Applications/Tool.app/Contents/MacOS/Tool", "binary")
        try fx.writePlist("/Applications/Tool.app/Contents/Info.plist", ["CFBundleExecutable": "Tool", "CFBundleIdentifier": "test.sauber.tool"])
        let target = FileHash.target(for: fx.url("/Applications/Tool.app"))
        #expect(target?.lastPathComponent == "Tool")
        #expect(FileHash.target(for: fx.url("/Applications/Tool.app/Contents/MacOS/Tool"))?.lastPathComponent == "Tool")
        #expect(FileHash.target(for: try fx.folder("~/Downloads/folder")) == nil)
    }

    @Test func theKeyStaysOutOfTheKeychainInTestsAndTheDemo() throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        #expect(VirusTotalKey.store(for: fx.context) is MemorySecret)
        #expect(VirusTotalKey.store(for: .demo()) is MemorySecret)

        let secret = MemorySecret()
        #expect(secret.read() == nil)
        secret.save("abc123")
        #expect(secret.read() == "abc123")
        secret.remove()
        #expect(secret.read() == nil)
    }

    @Test func lookupsAreOffUntilTheUserTurnsThemOn() {
        #expect(SauberSettings().virusTotalLookups == false)
    }
}
