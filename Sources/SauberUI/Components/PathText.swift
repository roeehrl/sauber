import AppKit
import SauberCore
import SwiftUI

/// Where a shown path leads, and what copying it gives.
enum PathPlace: Equatable {
    /// Finder shows these, selected, in the folder they share.
    case select([URL])
    /// None of them is there any more: Finder opens the nearest folder that is.
    case open(URL)

    /// What to show for the places behind a path. Of places in several folders those beside
    /// the first are shown, so that one click never opens a pile of windows.
    static func find(_ urls: [URL], exists: (URL) -> Bool = { FSScan.exists($0) }) -> PathPlace? {
        guard let first = urls.first else { return nil }
        let there = urls.filter(exists)
        if let shown = there.first {
            let folder = shown.deletingLastPathComponent().path
            return .select(there.filter { $0.deletingLastPathComponent().path == folder })
        }
        var folder = first.standardizedFileURL
        while folder.path != "/" {
            folder.deleteLastPathComponent()
            if exists(folder) { return .open(folder) }
        }
        return nil
    }

    /// The full paths, one to a line: "~" means nothing to many programs.
    static func text(_ urls: [URL]) -> String {
        urls.map(\.path).joined(separator: "\n")
    }

    static func show(_ urls: [URL]) {
        switch find(urls) {
        case .select(let items): NSWorkspace.shared.activateFileViewerSelecting(items)
        case .open(let folder): NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
        case nil: break
        }
    }

    static func copy(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text(urls), forType: .string)
    }
}

extension EnvironmentValues {
    /// What a click on a path does. Tests put their own here.
    @Entry var showPlaces: @MainActor @Sendable ([URL]) -> Void = { PathPlace.show($0) }
}

/// A path the user can click: Finder shows what is there. A right click also offers to copy it.
/// Set the font, the colour and the line limit on it as on a `Text`.
struct PathText: View {
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(\.showPlaces) private var showPlaces
    @State private var hovering = false
    private let text: String
    private let places: [URL]?

    /// - Parameters:
    ///   - text: The path as it is shown, perhaps shortened, or a line that stands for it.
    ///   - places: What it stands for. Left out, the text itself is the path. Empty, there is
    ///     nothing to show and the text is plain.
    init(_ text: String, places: [URL]? = nil) {
        self.text = text
        self.places = places
    }

    var body: some View {
        let urls = places ?? (app.map { [$0.context.env.expand(text)] } ?? [])
        if urls.isEmpty {
            Text(text)
        } else {
            Button {
                // The sample data's folders are on no disk.
                if app?.context.isDemo != true { showPlaces(urls) }
            } label: {
                Text(text).underline(hovering).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .onHover { hovering = $0 }
            .help(PathPlace.text(Array(urls.prefix(6))) + "\n" + L("Click to reveal in Finder. Right-click to copy the path."))
            .accessibilityLabel(text)
            .accessibilityHint(L("Reveal in Finder"))
            .pathMenu(urls)
        }
    }
}

extension View {
    /// Reveal in Finder and Copy Path on a right click. Nothing when there are no places.
    @ViewBuilder func pathMenu(_ urls: [URL]) -> some View {
        if urls.isEmpty { self } else { modifier(PathMenu(urls: urls)) }
    }
}

private struct PathMenu: ViewModifier {
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(\.showPlaces) private var showPlaces
    let urls: [URL]

    func body(content: Content) -> some View {
        content.contextMenu {
            Button(L("Reveal in Finder")) { showPlaces(urls) }.disabled(app?.context.isDemo == true)
            Button(L("Copy Path")) { PathPlace.copy(urls) }
        }
    }
}
