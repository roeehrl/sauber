import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SauberCore
@testable import SauberUI

/// Draws what agents add to the windows. With `SAUBER_PICTURES` set to a folder, the pictures
/// stay there to be looked at.
@MainActor @Suite(.serialized) struct AgentWindowPictures {
    private func picture(_ name: String, _ view: some View, size: CGSize, dark: Bool = true) throws -> NSBitmapImageRep {
        let data = try Snapshot.png(of: AnyView(view), size: size, dark: dark)
        if let folder = ProcessInfo.processInfo.environment["SAUBER_PICTURES"] {
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        return try #require(NSBitmapImageRep(data: data))
    }

    @Test func theBarAndTheMarksAreDrawn() async throws {
        let home = try AppHome()
        defer { home.remove() }
        let app = makeApp(home.context())
        app.settings.value.appearance = .dark
        await AppModel.look(app.systemJunk)
        let main = app.agents.window.main
        app.agents.window.presence = { _ in .shown }
        app.agents.window.hold = { _ in nil }
        let session = AgentSession(name: "Claude Code")
        app.agents.add(session)

        let item = try #require(app.systemJunk.report?.items.first)
        let shown = await app.agents.call(
            try #require(AgentTool.find("sauber_gui_show")), ["screen": "systemJunk", "params": ["row": .string(item.id)]], for: session)
        #expect(shown["structuredContent"]?["answer"]?.string == "ok", "\(shown.text)")
        #expect(app.selection == .systemJunk)

        let window = MainWindow().environment(app)
        _ = try picture("agents-before", window, size: MainWindow.defaultSize)
        let row = try #require(main.board.visible.first { $0.kind == .row })
        #expect(row.label == item.title && row.value == "selected")
        session.did("clean.preview")
        let marks: [JSON] = [
            ["shape": "outline", "target": ["id": .string(row.id)], "text": "Safe: it is made again when needed", "color": "green"],
            ["shape": "pointer", "target": ["id": "heading:screen"], "text": "Here is what I found"],
            ["shape": "arrow", "target": ["at": [0.9, 0.94]], "text": "This clears it", "color": "amber"],
            ["shape": "step", "target": ["at": [0.5, 0.6]], "text": "First this"],
            ["shape": "note", "target": ["at": [0.55, 0.75]], "text": "A longer note, to see how the lines of it break when there is more to say than fits on one."],
        ]
        let answer = await app.agents.call(try #require(AgentTool.find("sauber_gui_mark")), ["marks": .array(marks)], for: session)
        #expect(answer["isError"]?.bool == false, "\(answer.text)")
        #expect(main.marks.all.count == marks.count)
        _ = try picture("agents-marks", window, size: MainWindow.defaultSize)
        app.settings.value.appearance = .light
        _ = try picture("agents-marks-light", window, size: MainWindow.defaultSize, dark: false)

        app.agents.stop()
        #expect(main.marks.all.isEmpty)
        app.settings.value.appearance = .dark
        _ = try picture("agents-stopped", window, size: MainWindow.defaultSize)
        app.settingsTab = .agents
        _ = try picture("agents-settings", SettingsWindow().environment(app), size: SettingsWindow.size)
        _ = try picture("agents-popover", MenuBarPopover().background(Theme.dark.bg).environment(app), size: CGSize(width: 360, height: 360))
        for (name, bytes) in [("Holiday 2019.mov", 4_200_000_000), ("Archive.zip", 850_000_000)] as [(String, Int64)] {
            let trashed = try home.file("bin/\(name)", bytes: 10)
            await app.context.journal.record(original: home.home.appendingPathComponent("Movies/\(name)"), trashed: trashed, bytes: bytes)
        }
        await app.putBack.refresh()
        #expect(app.putBack.items.count == 2)
        _ = try picture("put-back", Themed(appearance: .dark) { PutBackSheet() }.environment(app), size: CGSize(width: 640, height: 480))
    }
}
