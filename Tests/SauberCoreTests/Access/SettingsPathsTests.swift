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
        let link = try fx.link("~/Linked", to: projects)
        let change = SettingsPaths.adding([file, link, fx.root, projects, fx.home], to: [], purpose: .projectFolders, env: fx.env)
        // The home folder is allowed, and takes the place of the folder inside it.
        #expect(change.paths == ["~"])
        #expect(change.notes == [
            "~/notes.txt is not a folder.",
            "~/Linked is a link, and a scan does not follow links.",
            "The whole disk is too much to search for projects. Pick a folder.",
        ])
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
