import SwiftUI

/// The icons the design uses, each drawn with an SF Symbol.
public enum Icon: String, Sendable, CaseIterable {
    case tiles, sparkle, code, archive, copies, window, power, sliders, treemap, shield, shieldCheck
    case gear, search, chevron, chevronDown, check, dash, refresh, reveal, info, warn, lock, trash
    case folder, doc, clock, box, layers, phone, hammer, chip, memory, net, play, stop, dots, eye
    case globe, bolt, calendar, close, arrow, drive, plus, filter, bug, camera, screen, cloud, undo
    case key, download, photo, film, music, app, person, wifi, terminal, externalDrive

    public var symbol: String {
        switch self {
        case .tiles: "square.grid.2x2"
        case .sparkle: "sparkles"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .archive: "archivebox"
        case .copies: "square.on.square"
        case .window: "macwindow"
        case .power: "power"
        case .sliders: "slider.horizontal.3"
        case .treemap: "rectangle.split.2x2"
        case .shield: "shield"
        case .shieldCheck: "checkmark.shield"
        case .gear: "gearshape"
        case .search: "magnifyingglass"
        case .chevron: "chevron.right"
        case .chevronDown: "chevron.down"
        case .check: "checkmark"
        case .dash: "minus"
        case .refresh: "arrow.clockwise"
        case .reveal: "arrow.up.right.square"
        case .info: "info.circle"
        case .warn: "exclamationmark.triangle"
        case .lock: "lock"
        case .trash: "trash"
        case .folder: "folder"
        case .doc: "doc"
        case .clock: "clock"
        case .box: "shippingbox"
        case .layers: "square.3.layers.3d"
        case .phone: "iphone"
        case .hammer: "hammer"
        case .chip: "cpu"
        case .memory: "memorychip"
        case .net: "arrow.up.arrow.down"
        case .play: "play"
        case .stop: "stop"
        case .dots: "ellipsis"
        case .eye: "eye"
        case .globe: "globe"
        case .bolt: "bolt"
        case .calendar: "calendar"
        case .close: "xmark"
        case .arrow: "arrow.right"
        case .drive: "internaldrive"
        case .plus: "plus"
        case .filter: "line.3.horizontal.decrease"
        case .bug: "ladybug"
        case .camera: "camera"
        case .screen: "display"
        case .cloud: "cloud"
        case .undo: "arrow.uturn.backward"
        case .key: "key"
        case .download: "arrow.down.to.line"
        case .photo: "photo"
        case .film: "film"
        case .music: "music.note"
        case .app: "app"
        case .person: "person"
        case .wifi: "wifi"
        case .terminal: "terminal"
        case .externalDrive: "externaldrive"
        }
    }
}

/// An icon in a square box of `size` points.
public struct SBIcon: View {
    let icon: Icon
    let size: CGFloat
    let weight: Font.Weight

    public init(_ icon: Icon, size: CGFloat = 18, weight: Font.Weight = .medium) {
        self.icon = icon
        self.size = size
        self.weight = weight
    }

    public var body: some View {
        Image(systemName: icon.symbol)
            .font(.system(size: size * 0.78, weight: weight))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
