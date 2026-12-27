import CoreGraphics
import Foundation
import Testing
@testable import SauberCore

/// The panel that stays beside System Settings while Full Disk Access is turned on.
@Suite struct AccessGuideTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let panel = CGSize(width: 300, height: 360)

    @Test func accessThatIsThereEndsTheGuideWhateverWasSaid() {
        #expect(AccessGuide.step(access: .granted, saidItIsOn: false) == .done)
        #expect(AccessGuide.step(access: .granted, saidItIsOn: true) == .done)
    }

    @Test func untilThenItAsksForTheSwitchAndThenToReopen() {
        #expect(AccessGuide.step(access: .missing, saidItIsOn: false) == .turnOn)
        #expect(AccessGuide.step(access: .unknown, saidItIsOn: false) == .turnOn)
        #expect(AccessGuide.step(access: .missing, saidItIsOn: true) == .reopen)
    }

    @Test func theSecondQuestionBeganWithMacOS27Point3() {
        func asks(_ major: Int, _ minor: Int) -> Bool {
            AccessGuide.asksWhatToReach(OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0))
        }
        #expect(!asks(15, 6))
        #expect(!asks(26, 4))
        #expect(!asks(27, 0))
        #expect(!asks(27, 2))
        #expect(asks(27, 3))
        #expect(asks(27, 4))
        #expect(asks(28, 0))
    }

    @Test func thePanelShowsOnlyOverSystemSettingsOrSauber() {
        let own = "io.github.roeehrl.sauber"
        #expect(AccessGuide.showsPanel(settingsIsOpen: true, frontApp: AccessGuide.settingsBundleID, own: own))
        #expect(AccessGuide.showsPanel(settingsIsOpen: true, frontApp: own, own: own))
        #expect(!AccessGuide.showsPanel(settingsIsOpen: true, frontApp: "com.apple.Safari", own: own))
        #expect(!AccessGuide.showsPanel(settingsIsOpen: false, frontApp: AccessGuide.settingsBundleID, own: own))
        #expect(!AccessGuide.showsPanel(settingsIsOpen: true, frontApp: nil, own: own))
    }

    @Test func itStandsToTheRightLevelWithTheTop() {
        let settings = CGRect(x: 200, y: 150, width: 720, height: 600)
        let origin = AccessGuide.panelOrigin(settings: settings, panel: panel, screen: screen)
        #expect(origin == CGPoint(x: 932, y: 390))
    }

    @Test func withNoRoomOnTheRightItStandsToTheLeft() {
        let settings = CGRect(x: 600, y: 150, width: 720, height: 600)
        let origin = AccessGuide.panelOrigin(settings: settings, panel: panel, screen: screen)
        #expect(origin == CGPoint(x: 288, y: 390))
    }

    @Test func withNoRoomBesideItTakesTheLowerRightCorner() {
        let settings = CGRect(x: 100, y: 50, width: 1240, height: 800)
        let origin = AccessGuide.panelOrigin(settings: settings, panel: panel, screen: screen)
        #expect(origin == CGPoint(x: 1028, y: 62))
    }

    @Test func itNeverLeavesTheScreen() {
        // System Settings hangs off the top and the right of the screen.
        let settings = CGRect(x: 900, y: 500, width: 720, height: 600)
        let origin = AccessGuide.panelOrigin(settings: settings, panel: panel, screen: screen)
        #expect(screen.contains(CGRect(origin: origin, size: panel)))
        // A screen smaller than the panel: its corner still lies on the screen.
        let small = CGRect(x: 0, y: 0, width: 200, height: 200)
        let onSmall = AccessGuide.panelOrigin(settings: CGRect(x: 0, y: 0, width: 200, height: 200), panel: panel, screen: small)
        #expect(onSmall == .zero)
    }

    @Test func aSecondScreenIsMeasuredFromItsOwnEdges() {
        let second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let settings = CGRect(x: 1600, y: 300, width: 720, height: 600)
        let origin = AccessGuide.panelOrigin(settings: settings, panel: panel, screen: second)
        #expect(origin == CGPoint(x: 2332, y: 540))
    }

    @Test func aFrameFromTheWindowListIsTurnedUpsideDown() {
        let listed = CGRect(x: 200, y: 100, width: 720, height: 600)
        #expect(AccessGuide.flipped(listed, mainScreenHeight: 900) == CGRect(x: 200, y: 200, width: 720, height: 600))
    }
}
