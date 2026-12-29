import AppKit
import SwiftUI
import Testing
@testable import SauberUI

/// What a click on a shown path opens, and what copying it gives. No Finder is asked.
@MainActor @Suite struct PathTextTests {
    private func url(_ path: String) -> URL { URL(fileURLWithPath: path) }

    @Test func whatIsThereIsSelectedInItsFolder() {
        let cache = url("/Users/you/Library/Caches/com.vendor.app")
        #expect(PathPlace.find([cache]) { _ in true } == .select([cache]))
        #expect(PathPlace.find([]) { _ in true } == nil)
    }

    @Test func placesInSeveralFoldersOpenOneWindow() {
        let a = url("/Users/you/Library/Preferences/a.plist"), b = url("/Users/you/Library/Preferences/b.plist")
        let c = url("/Users/you/Library/Caches/a")
        #expect(PathPlace.find([a, c, b]) { _ in true } == .select([a, b]))
        // What is gone is passed over.
        #expect(PathPlace.find([a, c]) { $0 == c } == .select([c]))
    }

    @Test func aPathThatIsGoneOpensTheNearestFolder() {
        let gone = url("/Users/you/Library/Caches/tool/cache")
        #expect(PathPlace.find([gone]) { $0.path == "/Users/you/Library/Caches" || $0.path == "/Users" }
            == .open(URL(fileURLWithPath: "/Users/you/Library/Caches", isDirectory: true)))
    }

    @Test func copyingGivesFullPathsOneToALine() {
        #expect(PathPlace.text([url("/Users/you/a b"), url("/tmp/c")]) == "/Users/you/a b\n/tmp/c")
    }

    private struct Row: Identifiable { let id: String }

    /// A click on the path of a table row shows it; a click beside it selects the row.
    @Test func aClickInATableRowReachesThePath() async throws {
        let place = url("/Users/you/Library/Caches/tool")
        var shown: [[URL]] = [], selected: [String] = []
        let table = SBTable(
            columns: [
                SBColumn("Name", width: 0.6) { (_: Row) in TwoLine("tool", "~/Library/Caches/tool", places: [place]) },
                SBColumn("Size", width: 0.4) { _ in Num("1 GB") },
            ],
            rows: [Row(id: "tool")], rowHeight: 46, places: { _ in [place] }, onSelect: { selected.append($0.id) })
            .environment(\.showPlaces) { shown.append($0) }
            .frame(width: 600, height: 200)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: table)
        window.contentView = host
        // Views get clicks only in a window that is up: far off every screen, and never in front.
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        window.orderBack(nil)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))

        /// From the top left of the table.
        func click(_ x: CGFloat, _ y: CGFloat) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: 200 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        // The header is 33 points high; the path is the lower line of the 45 point row.
        try await click(40, 33 + 31)
        #expect(shown == [[place]])
        #expect(selected.isEmpty)
        try await click(420, 33 + 22)
        #expect(shown.count == 1)
        #expect(selected == ["tool"])
        window.close()
    }
}
