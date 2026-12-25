import Foundation
import Testing
@testable import SauberCore
@testable import SauberUI

/// The model behind the System Junk screen, on a home folder of fixtures.
@MainActor @Suite struct SystemJunkModelTests {
    /// A stand-in home folder with two caches and a folder of logs.
    private func home() throws -> (base: URL, context: AppContext) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("sauber-junk-model-" + UUID().uuidString).standardizedFileURL
        let home = base.appendingPathComponent("Users/you")
        for path in ["Library/Caches/com.example.one/data", "Library/Caches/com.example.two/data", "Library/Logs/Example/a.log"] {
            let url = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0x5A, count: 11_000_000).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3 * 86_400)], ofItemAtPath: url.path)
        }
        return (base, .fixture(home: home, root: base))
    }

    private func stoppedScan(_ model: SystemJunkModel) async {
        let scan = Task { await model.scan() }
        scan.cancel()
        await scan.value
    }

    @Test func stoppingARescanKeepsTheCompleteResult() async throws {
        let (base, context) = try home()
        defer { try? FileManager.default.removeItem(at: base) }
        let model = SystemJunkModel(context: context)
        await model.scan()
        let one = try #require(model.report?.items.first { $0.title == "com.example.one" })
        model.toggle(one)
        let totals = model.totals, selected = model.selectedBytes
        #expect(totals.foundBytes > selected && selected > 0)

        await stoppedScan(model)
        #expect(model.phase == .ready)
        #expect(model.totals == totals)
        #expect(model.selectedBytes == selected)
        #expect(!model.isSelected(one))
        #expect(model.measuredKinds.count == SystemJunkKindID.allCases.count)
    }

    @Test func stoppingTheFirstScanLeavesTheSectionUnscanned() async throws {
        let (base, context) = try home()
        defer { try? FileManager.default.removeItem(at: base) }
        let model = SystemJunkModel(context: context)
        await stoppedScan(model)
        #expect(model.phase == .idle)
        #expect(model.totals == .zero)
        #expect(model.measuredKinds.isEmpty)
        // The next one is not in its way.
        await model.scan()
        #expect(model.phase == .ready)
        #expect(model.totals.foundBytes >= 33_000_000)
    }
}
