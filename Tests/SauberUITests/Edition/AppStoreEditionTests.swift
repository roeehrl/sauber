import Foundation
import Testing
@testable import SauberCore
@testable import SauberUI

/// The edition for the Mac App Store: the same code with what Apple's rules forbid left out.
@MainActor @Suite(.serialized) struct AppStoreEditionTests {
    private func app(_ edition: Edition = .appStore) throws -> (AppHome, AppModel) {
        let home = try AppHome()
        var env = SystemEnvironment.fixture(home: home.home, root: home.root)
        env.edition = edition
        let context = AppContext(
            env: env, paths: AppPaths(support: home.root.appendingPathComponent("support")), settings: SettingsStore(file: nil),
            log: ActivityLog(directory: nil), journal: TrashJournal(file: nil), helper: UnavailableHelper(),
            moveToTrash: CleanEngine.fixtureTrash(home: home.home),
            folders: GrantedFolders(file: home.root.appendingPathComponent("support/folders.json"), scoped: false))
        return (home, makeApp(context))
    }

    @Test func theDirectEditionHasEverythingAndTheStoresHasNoneOfIt() {
        for feature in Edition.Feature.allCases {
            #expect(Edition.direct.has(feature))
            #expect(!Edition.appStore.has(feature), "\(feature)")
        }
    }

    @Test func whatTheStoreForbidsIsNotOnShow() throws {
        let (home, app) = try app()
        defer { home.remove() }
        #expect(!app.visibleSections.contains(.protection))
        #expect(app.visibleSections.contains(.maintenance) && app.title(of: .maintenance) == "Activity")
        #expect(app.visibleSettingsTabs == [.general, .scanning, .developer, .schedule, .menuBar, .exclusions])
        #expect(!app.startup.canChange)
        #expect(!app.checkedSections.contains { $0.section == .protection })

        let (other, direct) = try self.app(.direct)
        defer { other.remove() }
        #expect(direct.availableSections == SectionID.allCases)
        #expect(direct.visibleSettingsTabs == SettingsTab.allCases)
        #expect(direct.title(of: .maintenance) == "Maintenance" && direct.startup.canChange)
    }

    @Test func itsTextsPromiseOnlyWhatItCanDo() throws {
        let (home, app) = try app()
        defer { home.remove() }
        #expect(!app.developerDetail.contains("Simulators"))
        #expect(StartupReport.demo().items.allSatisfy { !app.startup.suggestsLDManager(for: $0) })

        let (other, direct) = try self.app(.direct)
        defer { other.remove() }
        #expect(direct.developerDetail.contains("Simulators"))
    }

    @Test func noAgentIsLetInUntilThePersonSaysSo() throws {
        let (home, app) = try app(.direct)
        defer { home.remove() }
        #expect(!app.settings.value.agentsEnabled)
        app.agents.matchSettings()
        #expect(!app.agents.isListening)
    }

    @Test func itListensForNoAgentsAndFollowsNoLinkToWhatItLacks() throws {
        let (home, app) = try app()
        defer { home.remove() }
        app.agents.matchSettings()
        #expect(!app.agents.isListening)
        app.open(URL(string: "sauber://protection")!)
        #expect(app.selection == .overview)
        app.open(URL(string: "sauber://settings.agents")!)
        #expect(app.settingsTab == .general)
        app.open(URL(string: "sauber://largeFiles")!)
        #expect(app.selection == .largeFiles)
    }

    @Test func nothingHappensUntilTheHomeFolderIsChosen() throws {
        let (home, app) = try app()
        defer { home.remove() }
        app.settings.value.hasFinishedFirstRun = true
        app.beginFirstRun()
        #expect(app.showsOnboarding, "it asks again whenever the folder is missing")
        #expect(app.access.fullDiskAccess == .missing)

        // Another folder does not do.
        app.access.pickFolder = { $0.appendingPathComponent("Library") }
        app.access.chooseHomeFolder()
        #expect(app.access.fullDiskAccess == .missing)
        #expect(app.access.folderError?.contains("not your home folder") == true)

        // Closing the panel changes nothing.
        app.access.pickFolder = { _ in nil }
        app.access.chooseHomeFolder()
        #expect(app.access.fullDiskAccess == .missing)

        app.access.pickFolder = { $0 }
        app.access.chooseHomeFolder()
        #expect(app.access.fullDiskAccess == .granted)
        #expect(app.access.folderError == nil)
        #expect(app.context.folders.covers(home.home.appendingPathComponent("Library/Caches")))
    }

    @Test func aChosenFolderIsThereAtTheNextStartAndCanBeForgotten() throws {
        let home = try AppHome()
        defer { home.remove() }
        let file = home.root.appendingPathComponent("folders.json")
        let first = GrantedFolders(file: file, scoped: false)
        #expect(first.restore().isEmpty)
        try first.grant(home.home)
        #expect(first.covers(home.home) && !first.covers(home.root))

        let second = GrantedFolders(file: file, scoped: false)
        #expect(!second.covers(home.home), "not before it was opened again")
        #expect(second.restore().map(\.path) == [home.home.path])
        #expect(second.covers(home.home.appendingPathComponent("Downloads/a")))
        #expect(!second.covers(URL(fileURLWithPath: home.home.path + "-other")))

        second.revoke(home.home)
        #expect(GrantedFolders(file: file, scoped: false).restore().isEmpty)
    }

    @Test func itScansAndCleansInsideTheHomeFolder() async throws {
        let (home, app) = try app()
        defer { home.remove() }
        app.access.pickFolder = { $0 }
        app.access.chooseHomeFolder()
        await AppModel.look(app.systemJunk)
        let item = try #require(app.systemJunk.report?.items.first { $0.id.contains("com.example.app") })
        _ = await app.systemJunk.clean(ids: [item.id])
        #expect(!home.exists(AppHome.junk))
        #expect(home.exists(AppHome.sessions))
    }
}
