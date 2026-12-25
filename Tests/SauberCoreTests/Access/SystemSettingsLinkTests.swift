import Foundation
import Testing
@testable import SauberCore

@Suite struct SystemSettingsLinkTests {
    @Test func everyLinkOpensSystemSettings() {
        for link in SystemSettingsLink.allCases {
            #expect(link.url.scheme == "x-apple.systempreferences")
        }
    }

    @Test func theLinksNameThePagesMacOS27Has() {
        #expect(SystemSettingsLink.privacyAndSecurity.url.absoluteString
            == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")
        #expect(SystemSettingsLink.fullDiskAccess.url.absoluteString
            == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")
        #expect(SystemSettingsLink.loginItems.url.absoluteString
            == "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
    }
}
