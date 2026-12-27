import CoreGraphics
import Foundation

/// What the small panel beside System Settings says and where it stands while the user
/// turns Full Disk Access on. macOS has no call that asks for this permission, so the panel
/// stays with the user in System Settings and Sauber goes on by itself once access is there.
public enum AccessGuide {
    /// What the panel shows.
    public enum Step: Sendable, Equatable {
        /// The user has yet to turn Sauber on in the list.
        case turnOn
        /// The user says the switch is on, but this copy of Sauber is still kept out: macOS
        /// lets an app in only after it is opened again.
        case reopen
        /// Sauber can read the guarded folders.
        case done
    }

    /// The step for what is known. Access that is there wins over everything else.
    public static func step(access: AccessProbe.Result, saidItIsOn: Bool) -> Step {
        if access == .granted { return .done }
        return saidItIsOn ? .reopen : .turnOn
    }

    /// Whether this macOS asks a second question after the switch: which folders the app may
    /// reach, or all of them. macOS 27.3 began to.
    public static func asksWhatToReach(_ version: OperatingSystemVersion) -> Bool {
        if version.majorVersion != 27 { return version.majorVersion > 27 }
        return version.minorVersion >= 3
    }

    /// Whether the panel is on the screen: only while System Settings or Sauber is the app
    /// in front, so it never floats over other work.
    public static func showsPanel(settingsIsOpen: Bool, frontApp: String?, own: String?) -> Bool {
        guard settingsIsOpen, let frontApp else { return false }
        return frontApp == settingsBundleID || frontApp == own
    }

    public static let settingsBundleID = "com.apple.systempreferences"

    /// The gap between System Settings and the panel.
    public static let gap: CGFloat = 12

    /// Where the panel stands for a System Settings window: beside it, level with its top.
    /// To the right when there is room, else to the left, else inside the window's lower
    /// right corner, where it covers the least of the list. All in the screen's coordinates,
    /// which count up from the bottom left; the answer is the panel's bottom left corner and
    /// always lies on `screen`.
    public static func panelOrigin(settings: CGRect, panel: CGSize, screen: CGRect) -> CGPoint {
        let top = min(settings.maxY, screen.maxY)
        var y = top - panel.height
        var x: CGFloat
        if settings.maxX + gap + panel.width <= screen.maxX {
            x = settings.maxX + gap
        } else if settings.minX - gap - panel.width >= screen.minX {
            x = settings.minX - gap - panel.width
        } else {
            x = settings.maxX - panel.width - gap
            y = settings.minY + gap
        }
        x = min(max(x, screen.minX), max(screen.minX, screen.maxX - panel.width))
        y = min(max(y, screen.minY), max(screen.minY, screen.maxY - panel.height))
        return CGPoint(x: x, y: y)
    }

    /// A window's frame as the window list gives it (counted down from the top of the main
    /// screen) in the coordinates windows are placed in (counted up from its bottom).
    public static func flipped(_ frame: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: mainScreenHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}
