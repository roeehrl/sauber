import Foundation
import Testing
@testable import SauberCore

/// The decisions that keep one app's files apart from another's. Every one of these is a
/// near miss that a loose match would get wrong.
@Suite struct AppMatchTests {
    @Test func aBundleIDMatchesOnlyItself() {
        #expect(AppMatch.isID("com.foo.app", "com.foo.app"))
        #expect(AppMatch.isID("COM.Foo.App", "com.foo.app"))
        #expect(!AppMatch.isID("com.foo.app2", "com.foo.app"))
        #expect(!AppMatch.isID("com.foo.app.helper", "com.foo.app"))
        #expect(!AppMatch.isID("com.foo.ap", "com.foo.app"))
        #expect(!AppMatch.isID("xcom.foo.app", "com.foo.app"))
        #expect(!AppMatch.isID("", ""))
        // An app may claim any ID. A vendor's shared folder is not up for claiming.
        #expect(!AppMatch.isID("Google", "google"))
        #expect(!AppMatch.isID("Caches", "Caches"))
    }

    @Test func aSuffixMustFollowTheWholeID() {
        #expect(AppMatch.isID("com.foo.app.plist", "com.foo.app", suffix: ".plist"))
        #expect(AppMatch.isID("com.foo.app.savedState", "com.foo.app", suffix: ".savedState"))
        #expect(!AppMatch.isID("com.foo.app2.plist", "com.foo.app", suffix: ".plist"))
        #expect(!AppMatch.isID("com.foo.app.helper.plist", "com.foo.app", suffix: ".plist"))
        #expect(!AppMatch.isID("com.foo.app", "com.foo.app", suffix: ".plist"))
    }

    @Test func aPerMachinePreferenceNeedsAHardwareID() {
        let uuid = "0A1B2C3D-1111-2222-3333-444455556666"
        #expect(AppMatch.isByHostPreference("com.foo.app.\(uuid).plist", "com.foo.app"))
        #expect(!AppMatch.isByHostPreference("com.foo.app2.\(uuid).plist", "com.foo.app"))
        #expect(!AppMatch.isByHostPreference("com.foo.app.helper.plist", "com.foo.app"))
        #expect(!AppMatch.isByHostPreference("com.foo.app.helper.\(uuid).plist", "com.foo.app"))
        #expect(!AppMatch.isByHostPreference("com.foo.app.plist", "com.foo.app"))
    }

    @Test func aLaunchAgentBelongsByItsLabel() {
        #expect(AppMatch.labelBelongs("com.foo.app", to: "com.foo.app"))
        #expect(AppMatch.labelBelongs("com.foo.app.helper", to: "com.foo.app"))
        #expect(AppMatch.labelBelongs("Com.Foo.App.Updater", to: "com.foo.app"))
        #expect(!AppMatch.labelBelongs("com.foo.app2", to: "com.foo.app"))
        #expect(!AppMatch.labelBelongs("com.foo.app2.helper", to: "com.foo.app"))
        #expect(!AppMatch.labelBelongs("com.foo", to: "com.foo.app"))
        #expect(!AppMatch.labelBelongs("anything", to: ""))
        #expect(!AppMatch.labelBelongs("com.foo.app", to: "com"))
    }

    @Test func anAppNameMatchesOnlyTheWholeName() {
        #expect(AppMatch.isName("Notes", "Notes"))
        #expect(AppMatch.isName("notes", "Notes"))
        #expect(!AppMatch.isName("Notesnook", "Notes"))
        #expect(!AppMatch.isName("Notes 2", "Notes"))
        #expect(!AppMatch.isName("My Notes", "Notes"))
        #expect(!AppMatch.isName("Note", "Notes"))
    }

    @Test func sharedFolderNamesBelongToNoApp() {
        // An app that happens to be called "Google" does not get the folder every Google app shares.
        #expect(!AppMatch.isName("Google", "Google"))
        #expect(!AppMatch.isName("Microsoft", "Microsoft"))
        #expect(!AppMatch.isName("Caches", "Caches"))
        // An app that calls itself by another app's ID gets nothing of it.
        #expect(!AppMatch.isName("com.other.app", "com.other.app"))
        #expect(!AppMatch.isUserLibrary("Documents", appName: "Documents"))
    }

    @Test func theUsersOwnFoldersAreFoundByExactName() {
        #expect(AppMatch.isUserLibrary("GarageBand", appName: "GarageBand"))
        #expect(AppMatch.isUserLibrary("iMovie Library.imovielibrary", appName: "iMovie"))
        #expect(AppMatch.isUserLibrary("iMovie Theater.theater", appName: "iMovie"))
        #expect(AppMatch.isUserLibrary("Foo Projects", appName: "Foo"))
        #expect(!AppMatch.isUserLibrary("Notesnook", appName: "Notes"))
        #expect(!AppMatch.isUserLibrary("Notes.txt", appName: "Notes"))
        #expect(!AppMatch.isUserLibrary("iMovie Library backup", appName: "iMovie"))
        #expect(!AppMatch.isUserLibrary("Old iMovie Library", appName: "iMovie"))
    }

    @Test func invisibleMarksAreTakenOffNames() {
        // Some apps put a left-to-right mark in front of their display name.
        #expect(AppBundleReader.clean("\u{200E}WhatsApp ") == "WhatsApp")
        #expect(AppBundleReader.clean(nil) == nil)
    }

    @Test func vendorNamesLoseTheirLegalForm() {
        #expect(AppBundleReader.shortCompany("Google LLC") == "Google")
        #expect(AppBundleReader.shortCompany("Tailscale Inc.") == "Tailscale")
        #expect(AppBundleReader.shortCompany("Example Software, Inc.") == "Example Software")
        #expect(AppBundleReader.shortCompany("Serhiy Mytrovtsiy") == "Serhiy Mytrovtsiy")
        #expect(AppBundleReader.developerName(inSummary: "Developer ID Application: Google LLC (EQHXZ8M8AV)") == "Google LLC")
        #expect(AppBundleReader.developerName(inSummary: "Apple Mac OS Application Signing") == nil)
    }

    @Test func theVendorComesFromTheSignatureOrTheStore() {
        let google = AppSignature(teamID: "EQHXZ8M8AV", organization: "Google LLC", summary: "Developer ID Application: Google LLC (EQHXZ8M8AV)")
        #expect(AppBundleReader.vendor(bundleID: "com.google.Chrome", hasStoreReceipt: false, signature: google) == "Google")
        #expect(AppBundleReader.vendor(bundleID: "com.apple.iMovieApp", hasStoreReceipt: true, signature: nil) == "Apple")
        let store = AppSignature(teamID: "57T9237FN3", organization: "Apple Inc.", summary: "Apple Mac OS Application Signing")
        #expect(AppBundleReader.vendor(bundleID: "net.whatsapp.WhatsApp", hasStoreReceipt: true, signature: store) == "Mac App Store")
        #expect(AppBundleReader.vendor(bundleID: "org.example.tool", hasStoreReceipt: false, signature: nil) == "Unsigned")
    }

    @Test func standInIconLetters() {
        #expect(InstalledApp.letters(for: "Xcode") == "Xc")
        #expect(InstalledApp.letters(for: "iTerm") == "iT")
        #expect(InstalledApp.letters(for: "Google Chrome") == "GC")
    }
}
