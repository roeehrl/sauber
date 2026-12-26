import Foundation
import Testing
@testable import SauberCore

@Suite struct SettingsPathsTests {
    @Test func pathsAreStoredTheWaySauberShowsThem() throws {
        let fx = try AccessFixture()
        let projects = try fx.folder("~/Projects")
        let work = try fx.folder("/Volumes/Work")
        #expect(SettingsPaths.stored(projects, env: fx.env) == "~/Projects")
        #expect(SettingsPaths.stored(work, env: fx.env) == "/Volumes/Work")
        #expect(SettingsPaths.stored(projects.appendingPathComponent("a/../b"), env: fx.env) == "~/Projects/b")
    }

    @Test func aStoredPathExpandsBackToWhatWasPicked() throws {
        let fx = try AccessFixture()
        let picked = [try fx.folder("~/Projects/atlas"), try fx.folder("/Volumes/Work"), try fx.file("~/Movies/talk.mov")]
        let change = SettingsPaths.adding(picked, to: [], purpose: .exclusions, env: fx.env)
        #expect(change.notes.isEmpty)
        #expect(change.paths == ["~/Projects/atlas", "/Volumes/Work", "~/Movies/talk.mov"])
        #expect(change.paths.map { fx.env.expand($0).standardizedFileURL.path } == picked.map(\.path))
    }

    @Test func aPathIsListedOnce() throws {
        let fx = try AccessFixture()
        let projects = try fx.folder("~/Projects")
        let change = SettingsPaths.adding([projects, projects], to: ["~/Projects"], purpose: .projectFolders, env: fx.env)
        #expect(change.paths == ["~/Projects"])
        #expect(change.notes.isEmpty)
    }

    @Test func aPathInsideAListedOneIsLeftOutAndSaysSo() throws {
        let fx = try AccessFixture()
        try fx.folder("~/Projects")
        let inner = try fx.folder("~/Projects/atlas")
        let change = SettingsPaths.adding([inner], to: ["~/Projects"], purpose: .exclusions, env: fx.env)
        #expect(change.paths == ["~/Projects"])
        #expect(change.notes == ["~/Projects/atlas is already inside ~/Projects."])
    }

    @Test func aPathThatCoversListedOnesReplacesThem() throws {
        let fx = try AccessFixture()
        try fx.folder("~/Projects/atlas")
        try fx.folder("~/Projects/harbor-api")
        try fx.folder("~/Projects-old")
        let outer = fx.env.expand("~/Projects")
        let change = SettingsPaths.adding(
            [outer], to: ["~/Projects/atlas", "~/Movies", "~/Projects/harbor-api", "~/Projects-old"],
            purpose: .projectFolders, env: fx.env)
        #expect(change.paths == ["~/Movies", "~/Projects-old", "~/Projects"])
        #expect(change.notes.isEmpty)
    }

    @Test func aNameThatOnlyStartsTheSameIsNotInside() throws {
        let fx = try AccessFixture()
        #expect(SettingsPaths.covers(fx.env.expand("~/Projects"), fx.env.expand("~/Projects/atlas")))
        #expect(SettingsPaths.covers(fx.env.expand("~/Projects"), fx.env.expand("~/Projects")))
        #expect(!SettingsPaths.covers(fx.env.expand("~/Projects"), fx.env.expand("~/Projects-old")))
        #expect(!SettingsPaths.covers(fx.env.expand("~/Projects/atlas"), fx.env.expand("~/Projects")))
        #expect(SettingsPaths.covers(URL(fileURLWithPath: "/"), URL(fileURLWithPath: "/Users")))
    }

    @Test func theWholeDiskAndTheHomeFolderCannotBeExcluded() throws {
        let fx = try AccessFixture()
        let change = SettingsPaths.adding([fx.root, fx.home], to: ["~/Movies"], purpose: .exclusions, env: fx.env)
        #expect(change.paths == ["~/Movies"])
        #expect(change.notes.count == 2)
    }

    @Test func somethingThatIsGoneCannotBeExcluded() throws {
        let fx = try AccessFixture()
        let change = SettingsPaths.adding([fx.env.expand("~/Gone")], to: [], purpose: .exclusions, env: fx.env)
        #expect(change.paths.isEmpty)
        #expect(change.notes == ["~/Gone is not there any more."])
    }

    @Test func projectFoldersMustBeRealFolders() throws {
        let fx = try AccessFixture()
        let projects = try fx.folder("~/Projects")
        let file = try fx.file("~/notes.txt")
        let dangling = try fx.link("~/Dangling", to: fx.env.expand("~/Nowhere"))
        let change = SettingsPaths.adding([file, dangling, fx.root, projects, fx.home], to: [], purpose: .projectFolders, env: fx.env)
        // The home folder is allowed, and takes the place of the folder inside it.
        #expect(change.paths == ["~"])
        #expect(change.notes == [
            "~/notes.txt is not a folder.",
            "~/Dangling is not a folder.",
            "The whole disk is too much to search for projects. Pick a folder.",
        ])
    }

    /// A scan never follows a link, so a project folder is stored as the folder it really is.
    @Test func aLinkedProjectFolderIsStoredAsTheFolderItPointsAt() throws {
        let fx = try AccessFixture()
        let work = try fx.folder("/Volumes/Work/Projects")
        try fx.folder("/Volumes/Work/Projects/atlas")
        let link = try fx.link("~/Projects", to: work)
        let change = SettingsPaths.adding([link], to: [], purpose: .projectFolders, env: fx.env)
        #expect(change.paths == ["/Volumes/Work/Projects"])
        #expect(change.notes == ["~/Projects is really at /Volumes/Work/Projects, which is what a scan searches."])
        // Picked again through the link, it is the same folder and is listed once.
        let again = SettingsPaths.adding(
            [link.appendingPathComponent("atlas"), link], to: change.paths, purpose: .projectFolders, env: fx.env)
        #expect(again.paths == ["/Volumes/Work/Projects"])
    }

    /// An exclusion picked through a link must hold where the files really are, which is
    /// where a scan meets them.
    @Test func anExclusionPickedThroughALinkIsListedBothWays() throws {
        let fx = try AccessFixture()
        let work = try fx.folder("/Volumes/Work/Projects")
        let atlas = try fx.folder("/Volumes/Work/Projects/atlas")
        let link = try fx.link("~/Projects", to: work)
        let change = SettingsPaths.adding(
            [link.appendingPathComponent("atlas")], to: [], purpose: .exclusions, env: fx.env)
        #expect(change.paths == ["~/Projects/atlas", "/Volumes/Work/Projects/atlas"])
        #expect(change.notes == [
            "~/Projects/atlas is really at /Volumes/Work/Projects/atlas. Both are listed, so a scan skips it either way.",
        ])
        let evaluator = RuleEvaluator(env: fx.env, exclusions: change.paths)
        #expect(evaluator.isExcluded(atlas.appendingPathComponent("target")))
        #expect(evaluator.isExcluded(link.appendingPathComponent("atlas/target")))
        #expect(!evaluator.isExcluded(work.appendingPathComponent("harbor")))

        // The link itself, picked as an exclusion, also excludes what it points at.
        let whole = SettingsPaths.adding([link], to: change.paths, purpose: .exclusions, env: fx.env)
        #expect(whole.paths == ["~/Projects", "/Volumes/Work/Projects"])
    }

    @Test func aFolderThatHoldsTheHomeFolderCannotBeExcluded() throws {
        let fx = try AccessFixture()
        let users = fx.home.deletingLastPathComponent()
        let link = try fx.link("/Volumes/Home", to: fx.home)
        let change = SettingsPaths.adding([users, link], to: [], purpose: .exclusions, env: fx.env)
        #expect(change.paths.isEmpty)
        #expect(change.notes.count == 2)
    }

    @Test func theRealPlaceOfAPath() throws {
        let fx = try AccessFixture()
        let projects = try fx.folder("~/Projects")
        let link = try fx.link("~/Linked", to: projects)
        #expect(SettingsPaths.real(projects, env: fx.env).path == projects.path)
        #expect(SettingsPaths.real(link, env: fx.env).path == projects.path)
        #expect(SettingsPaths.real(link.appendingPathComponent("../Linked/."), env: fx.env).path == projects.path)
        #expect(SettingsPaths.real(fx.home, env: fx.env).path == fx.home.path)
        #expect(SettingsPaths.real(fx.root, env: fx.env).path == fx.root.path)
        // Nothing there: it comes back as it was given.
        let gone = fx.env.expand("~/Gone/deeper")
        #expect(SettingsPaths.real(gone, env: fx.env).path == gone.path)
    }

    /// "/System/Volumes/Data/Users" is "/Users" by its long name. Only looks at the real disk.
    @Test func theDataVolumeIsNotAWayAroundTheList() {
        let env = SystemEnvironment(home: URL(fileURLWithPath: "/Users/tester"))
        #expect(SettingsPaths.real(URL(fileURLWithPath: "/System/Volumes/Data/Users"), env: env).path == "/Users")
        #expect(SettingsPaths.real(URL(fileURLWithPath: "/System/Volumes/Data"), env: env).path == "/")
        let change = SettingsPaths.adding(
            [URL(fileURLWithPath: "/System/Volumes/Data"), URL(fileURLWithPath: "/System/Volumes/Data/Users")],
            to: [], purpose: .exclusions, env: env)
        #expect(change.paths.isEmpty)
        #expect(change.notes.count == 2)
    }

    /// What the code that removes things asks: would this reach something excluded?
    @Test func removingAFolderThatHoldsAnExclusionTouchesIt() throws {
        let fx = try AccessFixture()
        let cache = try fx.folder("~/Library/Caches/com.example.app")
        let kept = try fx.folder("~/Library/Caches/com.example.app/Keep")
        try fx.folder("~/Library/Caches/com.example.other")
        let exclusions = SettingsPaths.adding([kept], to: [], purpose: .exclusions, env: fx.env).paths
        // The excluded folder, what is in it, and every folder that holds it.
        #expect(SettingsPaths.touchesExclusion(kept, exclusions: exclusions, env: fx.env))
        #expect(SettingsPaths.touchesExclusion(kept.appendingPathComponent("a/b"), exclusions: exclusions, env: fx.env))
        #expect(SettingsPaths.touchesExclusion(cache, exclusions: exclusions, env: fx.env))
        #expect(SettingsPaths.touchesExclusion(fx.env.expand("~/Library/Caches"), exclusions: exclusions, env: fx.env))
        // Its neighbours are not touched.
        #expect(!SettingsPaths.touchesExclusion(fx.env.expand("~/Library/Caches/com.example.other"), exclusions: exclusions, env: fx.env))
        #expect(!SettingsPaths.touchesExclusion(cache.appendingPathComponent("Keep-not"), exclusions: exclusions, env: fx.env))
        #expect(!SettingsPaths.touchesExclusion(cache, exclusions: [], env: fx.env))
        // Another spelling of the same place counts, and so does a way in through a link.
        #expect(SettingsPaths.touchesExclusion(fx.env.expand("~/library/caches/COM.EXAMPLE.APP"), exclusions: exclusions, env: fx.env))
        let link = try fx.link("~/Shortcut", to: cache)
        #expect(SettingsPaths.touchesExclusion(link.appendingPathComponent("Keep/file"), exclusions: exclusions, env: fx.env))
    }

    @Test func removingTakesOnlyTheNamedPath() {
        #expect(SettingsPaths.removing("~/b", from: ["~/a", "~/b", "~/c"]) == ["~/a", "~/c"])
        #expect(SettingsPaths.removing("~/z", from: ["~/a"]) == ["~/a"])
    }

    /// The stored form is what a scan reads: an excluded path and everything in it is
    /// skipped, and nothing beside it.
    @Test func aScanSkipsWhatWasExcluded() throws {
        let fx = try AccessFixture()
        let atlas = try fx.folder("~/Projects/atlas")
        try fx.folder("~/Projects/atlas-two")
        let work = try fx.folder("/Volumes/Work")
        let change = SettingsPaths.adding([atlas, work], to: [], purpose: .exclusions, env: fx.env)
        let evaluator = RuleEvaluator(env: fx.env, exclusions: change.paths)
        #expect(evaluator.isExcluded(atlas))
        #expect(evaluator.isExcluded(atlas.appendingPathComponent("target/debug")))
        #expect(evaluator.isExcluded(work.appendingPathComponent("cache")))
        #expect(!evaluator.isExcluded(fx.env.expand("~/Projects/atlas-two")))
        #expect(!evaluator.isExcluded(fx.env.expand("~/Projects")))
    }
}
