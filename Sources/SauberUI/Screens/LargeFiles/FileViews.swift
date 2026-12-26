import AVFoundation
import ImageIO
import QuickLookThumbnailing
import SauberCore
import SwiftUI

// Pieces that Large & Old Files and Duplicates share: how a file's date, kind and preview
// are shown, and the panels for "scanning" and "nothing here".

/// Dates as these two screens show them. Files here were last touched long ago, so the year
/// is always written: "3 Mar 2025".
enum FileDate {
    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    static func day(_ date: Date) -> String {
        dayFormat.string(from: date)
    }

    /// How much later or earlier `date` is than `reference`: "2 hours later", "3 days
    /// earlier", "at the same time".
    static func apart(_ date: Date, from reference: Date) -> String {
        let seconds = date.timeIntervalSince(reference)
        let gap = abs(seconds)
        let later = seconds >= 0
        if gap < 60 { return L("at the same time") }
        if gap < 3600 {
            let n = Int(gap / 60)
            return later ? L("\(n) minutes later") : L("\(n) minutes earlier")
        }
        if gap < 86_400 {
            let n = Int(gap / 3600)
            return later ? L("\(n) hours later") : L("\(n) hours earlier")
        }
        if gap < 86_400 * 60 {
            let n = Int(gap / 86_400)
            return later ? L("\(n) days later") : L("\(n) days earlier")
        }
        if gap < 86_400 * 365 {
            let n = Int(gap / (86_400 * 30))
            return later ? L("\(n) months later") : L("\(n) months earlier")
        }
        let n = Int(gap / (86_400 * 365))
        return later ? L("\(n) years later") : L("\(n) years earlier")
    }
}

extension FileKind {
    /// The glyph in the preview area when there is no picture of the file.
    var icon: Icon {
        switch self {
        case .diskImage: .drive
        case .video: .play
        case .archive, .installer: .box
        case .databaseDump, .database, .data, .modelWeights: .layers
        case .designFile, .photo: .photo
        case .presentation: .screen
        case .audio: .music
        case .log: .terminal
        case .pdf, .document, .spreadsheet, .other: .doc
        }
    }
}

/// The dark box at the top of an inspector. It shows a picture of the file when macOS can
/// draw one, and otherwise a glyph with the kind under it.
struct FilePreviewWell: View {
    @Environment(\.theme) private var t
    @Environment(\.displayScale) private var displayScale
    let kind: FileKind
    /// The words under the glyph: "Disk image".
    let caption: String
    /// A fact to add to the caption, such as a video's length. The sample data brings its own.
    var detail: String?
    /// The file to look at. Nil in the demo, where the files do not exist.
    let url: URL?

    @State private var thumbnail: CGImage?
    @State private var loadedDetail: String?

    private var captionText: String {
        guard let fact = detail ?? loadedDetail else { return caption }
        return "\(caption) · \(fact)"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        shape.fill(t.well)
            .aspectRatio(16.0 / 10.0, contentMode: .fit)
            .overlay {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: displayScale)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(10)
                } else {
                    VStack(spacing: 8) {
                        SBIcon(kind.icon, size: 34, weight: .light)
                        Text(captionText).font(.sb(11.5)).lineLimit(1)
                    }
                    .foregroundStyle(t.ink3)
                    .padding(.horizontal, 8)
                }
            }
            .overlay(alignment: .bottom) {
                if thumbnail != nil {
                    Text(captionText).font(.sb(11)).foregroundStyle(t.ink2).lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(height: 18)
                        .background(t.well.opacity(0.85), in: Capsule())
                        .padding(6)
                }
            }
            .overlay(shape.strokeBorder(t.line, lineWidth: 1))
            .clipShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(captionText)
            .task(id: url) {
                thumbnail = nil
                loadedDetail = nil
                guard let url else { return }
                async let picture = PreviewFacts.thumbnail(
                    of: url, kind: kind, size: CGSize(width: 320, height: 200), scale: displayScale)
                async let fact = PreviewFacts.detail(of: url, kind: kind)
                let (image, text) = await (picture, fact)
                guard !Task.isCancelled else { return }
                thumbnail = image
                loadedDetail = text
            }
    }
}

/// What can be read from a file to describe it in the preview area. Reads only, and only when
/// a row is selected.
///
/// A preview must not change what it describes: reading a file can move its access time, and
/// then the next scan would no longer call the file old. So photos and PDFs are read here
/// without a trace, and everything else is handed to macOS only when `FileFacts.canPreview`
/// says the read leaves none. iCloud placeholders are left alone, since looking inside one
/// would download it.
nonisolated enum PreviewFacts {
    /// Files larger than this are not read into memory for a preview.
    private static let maximumBytes: Int64 = 200_000_000

    /// A picture of the file's contents, if macOS has a way to draw one. No app icons: a
    /// generic icon says less than the glyph and the kind.
    static func thumbnail(of url: URL, kind: FileKind, size: CGSize, scale: CGFloat) async -> CGImage? {
        if kind == .photo {
            guard let source = imageSource(url) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(max(size.width, size.height) * scale),
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        guard FileFacts.canPreview(url.path) else { return nil }
        return await withCheckedContinuation { continuation in
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: size, scale: scale, representationTypes: .thumbnail)
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                continuation.resume(returning: representation?.cgImage)
            }
        }
    }

    /// A video's or a recording's length, a photo's size in pixels, a PDF's page count.
    static func detail(of url: URL, kind: FileKind) async -> String? {
        switch kind {
        case .video, .audio:
            guard FileFacts.canPreview(url.path),
                  let duration = try? await AVURLAsset(url: url).load(.duration), duration.isNumeric
            else { return nil }
            return length(seconds: duration.seconds)
        case .photo:
            guard let source = imageSource(url),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int
            else { return nil }
            return "\(width) × \(height)"
        case .pdf:
            guard let data = FileFacts.contents(url.path, limit: maximumBytes),
                  let provider = CGDataProvider(data: data as CFData),
                  let pages = CGPDFDocument(provider)?.numberOfPages, pages > 0
            else { return nil }
            return L("\(pages) pages")
        default:
            return nil
        }
    }

    private static func imageSource(_ url: URL) -> CGImageSource? {
        FileFacts.contents(url.path, limit: maximumBytes).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
    }

    /// "48 s", "1 min 52 s", "2 h 4 min"
    static func length(seconds: Double) -> String? {
        guard seconds.isFinite, seconds >= 1 else { return nil }
        let total = Int(seconds.rounded())
        let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60)
        if h > 0 { return L("\(h) h \(m) min") }
        if m > 0 { return L("\(m) min \(s) s") }
        return L("\(s) s")
    }
}

/// Label and value pairs for an inspector, like `KeyValueList`, but every value stays on one
/// line: a long one (a download site's name) is set a little smaller and then cut in the
/// middle, with the whole of it in a tooltip, where `KeyValueList` would break it mid-word.
struct FactList: View {
    @Environment(\.theme) private var t
    let pairs: [(String, String)]

    init(_ pairs: [(String, String)]) {
        self.pairs = pairs
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                HStack(spacing: 0) {
                    Text(pair.0).foregroundStyle(t.ink3).lineLimit(1).fixedSize()
                    Spacer(minLength: 12)
                    Text(pair.1).foregroundStyle(t.ink).tabular().lineLimit(1).truncationMode(.middle)
                        .minimumScaleFactor(0.9)
                        .help(pair.1)
                }
                .font(.sb(12))
                .frame(minHeight: 26)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A glass button that shares a row evenly with its neighbours, for the foot of an
/// inspector. `SBButton` pads its label by 14 points on each side, which leaves no room for
/// "Quick Look" beside "Reveal" in a 264-point inspector; the design gives these 8.
struct FitButton: View {
    let title: String
    let icon: Icon?
    let action: () -> Void

    init(_ title: String, icon: Icon? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { SBIcon(icon, size: 15) }
                Text(title).lineLimit(1)
            }
            .padding(.horizontal, -6)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(SBButtonStyle(kind: .glass, size: .medium))
    }
}

/// What a panel shows in place of its table: a scan in progress, or nothing to list.
struct SectionMessage<Action: View>: View {
    @Environment(\.theme) private var t
    let icon: Icon
    let busy: Bool
    let title: String
    let text: String
    let action: Action

    init(_ title: String, _ text: String, icon: Icon, busy: Bool = false, @ViewBuilder action: () -> Action) {
        self.title = title
        self.text = text
        self.icon = icon
        self.busy = busy
        self.action = action()
    }

    var body: some View {
        VStack(spacing: 10) {
            if busy {
                Spinner(size: 22)
            } else {
                IconTile(icon, size: 40)
            }
            Text(title).font(.sb(14, .semibold)).padding(.top, 4)
            Text(text).font(.sb(12.5)).foregroundStyle(t.ink3).multilineTextAlignment(.center)
                .lineLimit(3).truncationMode(.middle).frame(maxWidth: 420)
            action.padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension SectionMessage where Action == EmptyView {
    init(_ title: String, _ text: String, icon: Icon, busy: Bool = false) {
        self.init(title, text, icon: icon, busy: busy) { EmptyView() }
    }
}

/// A quiet line that names the folders a scan could not read.
struct UnreadableNote: View {
    @Environment(\.theme) private var t
    let folders: [String]

    var body: some View {
        if let first = folders.first {
            let rest = folders.count - 1
            HStack(spacing: 8) {
                SBIcon(.lock, size: 14)
                Text(rest > 0
                    ? L("Sauber could not read \(first) and \(rest) more folders, so files there are not listed. Full Disk Access lets it look.")
                    : L("Sauber could not read \(first), so files there are not listed. Full Disk Access lets it look."))
                    .font(.sb(11.5)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .foregroundStyle(t.ink3)
            .padding(.horizontal, 14)
            .frame(height: 32)
        }
    }
}
