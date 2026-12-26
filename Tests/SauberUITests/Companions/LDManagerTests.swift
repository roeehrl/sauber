import Foundation
import SwiftUI
import Testing
@testable import SauberCore
@testable import SauberUI

/// Sauber and LD Manager send each other to the right place and do nothing else.
@MainActor @Suite(.serialized) struct LDManagerTests {
    private static let there = URL(fileURLWithPath: "/Applications/LD Manager.app")

    private func app(installed: Bool, tooOld: Bool = false) throws -> (AppHome, AppModel, opened: () -> [URL]) {
        let home = try AppHome()
        let app = makeApp(home.context())
        final class Opened { var urls: [URL] = [] }
        let opened = Opened()
        app.startup.findLDManager = { (installed ? Self.there : nil, tooOld) }
        app.startup.openURL = { link, app in
            opened.urls.append(link)
            if let app { opened.urls.append(app) }
        }
        app.startup.loadDemo()
        app.startup.lookForLDManager()
        return (home, app, { opened.urls })
    }

    private func job(_ app: AppModel) throws -> StartupItem {
        try #require(app.startup.report?.items.first { $0.kind == .launchAgent && $0.source == .userAgents })
    }

    @Test func aJobLinksToItselfInLDManager() throws {
        let (home, app, _) = try app(installed: true)
        defer { home.remove() }
        let item = try job(app)
        let link = try #require(LDManager.link(to: item))
        let parts = try #require(URLComponents(url: link, resolvingAgainstBaseURL: false))
        #expect(parts.scheme == "ldmanager" && parts.host == "job")
        #expect(parts.queryItems == [URLQueryItem(name: "label", value: item.label), URLQueryItem(name: "scope", value: "user")])
        let login = try #require(app.startup.report?.items.first { $0.kind == .loginItem })
        #expect(LDManager.link(to: login) == nil, "LD Manager knows launchd jobs, not login items")
        var daemon = item
        daemon.source = .daemons
        #expect(LDManager.link(to: daemon)?.absoluteString.hasSuffix("scope=system") == true)
        var bundled = item
        bundled.source = .appBundle
        #expect(LDManager.link(to: bundled) == nil, "LD Manager does not list jobs inside an app")
        bundled.source = .systemRecord
        #expect(LDManager.link(to: bundled) == nil)
        var odd = item
        odd.label = "a job & more=1"
        #expect(URLComponents(url: try #require(LDManager.link(to: odd)), resolvingAgainstBaseURL: false)?.queryItems?.first?.value == odd.label)
    }

    @Test func withLDManagerThereIsAButtonAndNoSuggestion() throws {
        let (home, app, opened) = try app(installed: true)
        defer { home.remove() }
        let item = try job(app)
        #expect(app.startup.ldManager != nil)
        #expect(!app.startup.suggestsLDManager(for: item))
        app.startup.openInLDManager(item)
        #expect(opened() == [try #require(LDManager.link(to: item)), Self.there], "opened in LD Manager itself, whoever else claims the links")
    }

    @Test func withoutItThereIsOneLineThatCanBeClosedForGood() throws {
        let (home, app, opened) = try app(installed: false)
        defer { home.remove() }
        let item = try job(app)
        let login = try #require(app.startup.report?.items.first { $0.kind == .loginItem })
        #expect(app.startup.suggestsLDManager(for: item))
        #expect(!app.startup.suggestsLDManager(for: login))
        var bundled = item
        bundled.source = .appBundle
        #expect(!app.startup.suggestsLDManager(for: bundled))
        app.startup.openInLDManager(item)
        #expect(opened().isEmpty, "nothing is opened that is not there")
        app.startup.getLDManager()
        #expect(opened() == [LDManager.downloadPage])
        app.startup.hideLDManagerHint()
        #expect(!app.startup.suggestsLDManager(for: item))
        #expect(app.context.settings.value.hidesLDManagerHint, "it is a setting, so it stays closed")
    }

    /// 0.1.5 and earlier cannot be sent to a job. They update themselves.
    @Test func anLDManagerFromBeforeLinksGetsNeitherButtonNorSuggestion() throws {
        let (home, app, opened) = try app(installed: false, tooOld: true)
        defer { home.remove() }
        let item = try job(app)
        #expect(app.startup.ldManager == nil && app.startup.ldManagerIsTooOld)
        #expect(!app.startup.suggestsLDManager(for: item))
        app.startup.openInLDManager(item)
        #expect(opened().isEmpty)
    }

    @Test func aLinkFromLDManagerShowsTheJobOrTheApp() throws {
        let (home, app, _) = try app(installed: true)
        defer { home.remove() }
        let item = try job(app)
        app.startup.query = "something else"
        var link = URLComponents(string: "sauber://startup")!
        link.queryItems = [URLQueryItem(name: "label", value: item.label)]
        app.open(try #require(link.url))
        #expect(app.selection == .startup)
        #expect(app.startup.selectedItem?.id == item.id)
        app.open(URL(string: "sauber://startup?label=no.such.job")!)
        #expect(app.startup.notice?.contains("no.such.job") == true)
        #expect(app.startup.report?.items.contains { $0.id == item.id && $0.isOn == item.isOn } == true, "a link changes nothing")

        app.applications.loadDemo()
        let installed = try #require(app.applications.apps.last)
        app.open(URL(string: "sauber://applications?bundle=\(installed.bundleID.uppercased())")!)
        #expect(app.selection == .applications)
        #expect(app.applications.tab == .all && app.applications.focusedApp == installed.id)
        let left = try #require(app.applications.leftovers.last)
        app.open(URL(string: "sauber://applications?bundle=\(left.id)&tab=leftovers")!)
        #expect(app.applications.tab == .leftovers && app.applications.focusedLeftover == left.id)
        app.open(URL(string: "sauber://applications?bundle=com.nobody.nothing")!)
        #expect(app.applications.lastResult?.contains("com.nobody.nothing") == true)
        #expect(app.applications.selectedApps == Set(app.applications.report?.unusedApps.map(\.id) ?? []), "no tick moved")
    }

    /// The first-run sheet covers the window. What a link asked for is there when it closes.
    @Test func aLinkWaitsForTheFirstRunSheet() throws {
        let (home, app, _) = try app(installed: true)
        defer { home.remove() }
        let item = try job(app)
        app.showsOnboarding = true
        var link = URLComponents(string: "sauber://startup")!
        link.queryItems = [URLQueryItem(name: "label", value: item.label)]
        app.open(try #require(link.url))
        #expect(app.selection == .overview, "nothing moves behind the sheet")
        app.showsOnboarding = false
        app.heldLink.map { link in
            app.heldLink = nil
            app.open(link)
        }
        #expect(app.selection == .startup && app.startup.selectedItem?.id == item.id)
    }

    /// An agent gets the same link, and only when LD Manager is there to open it.
    @Test func agentsGetTheLinkToo() async throws {
        for installed in [true, false] {
            let agent = try AgentAtWork()
            agent.app.startup.findLDManager = { (installed ? Self.there : nil, false) }
            agent.app.startup.loadDemo()
            agent.app.startup.lookForLDManager()
            let rows = await agent.run("startup.list", ["limit": 50])["rows"]?.array ?? []
            #expect(rows.contains { $0["ld_manager"]?.string?.hasPrefix("ldmanager://job?label=") == true } == installed)
        }
    }

    @Test func theScreensAreDrawn() throws {
        for installed in [true, false] {
            let (home, app, _) = try app(installed: installed)
            defer { home.remove() }
            app.selection = .startup
            app.startup.select(try job(app))
            let data = try Snapshot.png(of: AnyView(MainWindow().environment(app)), size: MainWindow.defaultSize, dark: true)
            if let folder = ProcessInfo.processInfo.environment["SAUBER_PICTURES"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("ld-manager-\(installed ? "installed" : "missing").png"))
            }
            #expect(data.count > 50_000)
        }
    }
}
