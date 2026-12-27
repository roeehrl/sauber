import SauberCore
import SwiftUI

/// The Overview: one scan, one figure, one Clean button. It walks through four states:
/// before a scan, scanning, results, and cleaned.
public struct OverviewScreen: View {
    @Environment(AppModel.self) private var app

    public init() {}

    public var body: some View {
        switch app.phase {
        case .ready: OverviewReady()
        case .scanning: OverviewScanning()
        case .results, .cleaning: OverviewResults()
        case .done: OverviewDone()
        }
    }
}

// MARK: - Shared pieces

/// The top of every Overview state: small capitals, a headline, a sentence, and something
/// on the right.
struct OverviewHero<Headline: View, Sub: View, Trailing: View>: View {
    let eyebrow: String
    @ViewBuilder let headline: Headline
    @ViewBuilder let sub: Sub
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .bottom, spacing: 18) {
            VStack(alignment: .leading, spacing: 11) {
                Eyebrow(eyebrow)
                HStack(alignment: .firstTextBaseline, spacing: 14) { headline }
                    .frame(height: 62)
                sub.frame(minHeight: 18, alignment: .leading)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 20) { trailing }
                .fixedSize()
                .padding(.bottom, 2)
        }
        .padding(.top, 8)
        .padding(.bottom, 20)
    }
}

/// The big number with its unit.
struct BigFigure: View {
    @Environment(\.theme) private var t
    let number: String
    let unit: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(number).font(.sb(60, .semibold)).kerning(-2.1).tabular()
            Text(unit).font(.sb(60)).kerning(-2.1).foregroundStyle(t.ink2)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct Tagline: View {
    @Environment(\.theme) private var t
    let text: String

    var body: some View {
        Text(text).font(.sb(19)).kerning(-0.19).foregroundStyle(t.ink2).lineLimit(1)
    }
}

struct HeroSentence: View {
    @Environment(\.theme) private var t
    let text: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).lineLimit(1)
            // A narrow window: slightly smaller before it takes a second line from the map.
            Text(text).font(.sb(12)).lineLimit(1)
            Text(text).lineLimit(2)
        }
        .font(.sb(13)).foregroundStyle(t.ink2)
    }
}

struct StatFigure: View {
    @Environment(\.theme) private var t
    let label: String
    let value: String
    var accent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.sb(11.5)).foregroundStyle(t.ink3)
            Text(value).font(.sb(21, .semibold)).kerning(-0.42).tabular().foregroundStyle(accent ? t.accentText : t.ink)
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct BeforeAfter: View {
    @Environment(\.theme) private var t
    let beforeLabel: String
    let before: String
    let afterLabel: String
    let after: String

    var body: some View {
        StatFigure(label: beforeLabel, value: before)
        SBIcon(.arrow, size: 18).foregroundStyle(t.ink3).padding(.bottom, 5)
        StatFigure(label: afterLabel, value: after, accent: true)
    }
}

/// A row in the "Space to clear" list.
struct ClearRow<Lead: View, Action: View>: View {
    @Environment(\.theme) private var t
    let first: Bool
    let icon: Icon
    let tone: Tone
    let title: String
    let detail: String
    var size: String = ""
    var sub: String = ""
    var strong = true
    @ViewBuilder let lead: Lead
    @ViewBuilder let action: Action

    var body: some View {
        VStack(spacing: 0) {
            if !first { Hairline() }
            HStack(spacing: 14) {
                lead
                IconTile(icon, size: 30, tone: tone)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.sb(13.5, .semibold)).lineLimit(1)
                    Text(detail).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !size.isEmpty || !sub.isEmpty {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(size).font(.sb(14, .semibold)).foregroundStyle(strong ? t.ink : t.ink2)
                        Text(sub).font(.sb(11.5)).foregroundStyle(t.ink3)
                    }
                    .tabular()
                    .lineLimit(1)
                    .fixedSize()
                }
                action
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 58)
            .hoverRow()
            .agentPlace(.section, title, value: size.isEmpty ? nil : size)
        }
    }
}

/// A row in the "Also checked" list. The whole row opens the section.
struct HealthRow<Trailing: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    let first: Bool
    let icon: Icon
    var tone: Tone = .neutral
    let title: String
    let detail: String
    let action: () -> Void
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            if !first { Hairline() }
            Button(action: action) {
                HStack(spacing: 12) {
                    IconTile(icon, size: 30, tone: tone)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.sb(13.5, .semibold)).foregroundStyle(t.ink).lineLimit(1)
                        Text(detail).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    trailing
                    SBIcon(.chevron, size: 14).foregroundStyle(t.ink3)
                }
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .frame(height: 58)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverRow()
            .agentPlace(.section, title)
        }
    }
}

/// The two lists under the tile map, side by side, three to two.
struct LowerPanels<Left: View, Right: View>: View {
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 16
            let leftWidth = (geo.size.width - gap) * 0.6
            HStack(alignment: .top, spacing: gap) {
                Panel { VStack(spacing: 0) { left } }.frame(width: leftWidth)
                Panel { VStack(spacing: 0) { right } }.frame(width: geo.size.width - gap - leftWidth)
            }
        }
        .frame(height: 216)
        .padding(.top, 22)
    }
}

/// The frame all four states share.
struct OverviewLayout<Tools: View, Hero: View, Map: View, Left: View, Right: View, Footer: View>: View {
    @ViewBuilder let tools: Tools
    @ViewBuilder let hero: Hero
    @ViewBuilder let map: Map
    @Environment(AppModel.self) private var app
    let legend: [LegendItem]
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right
    @ViewBuilder let footer: Footer

    var body: some View {
        ScreenScaffold(L("Overview"), tools: { tools }) {
            hero
            map
            Legend(legend, note: app.tileNote).padding(.top, 14)
            LowerPanels(left: { left }, right: { right })
            Spacer(minLength: 0)
            footer
        }
    }
}

extension AppModel {
    func gb(_ bytes: Int64) -> String { ByteFormat.gigabytes(bytes, units: units) }
    func size(_ bytes: Int64) -> String { ByteFormat.string(bytes, units: units) }

    private var totalGigabytes: Double { Double(ByteFormat.wholeGigabytes(volume.totalBytes, units: units)) }
    private var gigabytesPerTile: Double { TileLayout.gigabytesPerTile(totalGigabytes: totalGigabytes) }

    /// What the Developer section holds, for its row.
    var developerDetail: String {
        edition.has(.tools) ? L("Simulators, package caches, stale build folders") : L("Package caches, stale build folders")
    }

    /// Whole tiles for the disk.
    var totalTiles: Int { max(Int((totalGigabytes / gigabytesPerTile).rounded()), 1) }

    /// What one tile stands for: "1 tile = 0.5 GB".
    var tileNote: String { L("1 tile = \(gigabytesPerTile.formatted(.number.locale(Locale(identifier: Localization.language == "en" ? "en_US" : Localization.language)).grouping(.never))) GB") }

    func tiles(_ parts: [(Int64, TileKind)]) -> [TileSegment] {
        let counts = TileLayout.tiles(for: parts.map { Double($0.0) }, total: totalTiles)
        return zip(counts, parts).map { TileSegment($0, $1.1) }
    }
}

/// Duplicates in the "Space to clear" list. Reading every file twice over takes longer than
/// the rest together, so it is not part of the one scan and has its own.
struct DuplicatesRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ClearRow(first: false, icon: .copies, tone: .neutral, title: L("Duplicates"),
                 detail: L("The same file more than once. This has a scan of its own")) {
            StatusDot(.idle)
        } action: {
            SBRowLink(L("Open")) { app.selection = .duplicates }
        }
    }
}

// MARK: - Before a scan

struct OverviewReady: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        let v = app.volume
        OverviewLayout(
            tools: {},
            hero: {
                OverviewHero(eyebrow: "\(v.name) · \(app.scheduledScan.map { L("weekly scan \(Fmt.ago($0.result.date))") } ?? L("not scanned yet"))") {
                    BigFigure(number: app.gb(v.usedBytes), unit: ByteFormat.unit(.gb))
                    Tagline(text: L("in use of \(app.size(v.totalBytes))"))
                } sub: {
                    HeroSentence(text: app.scheduledScanNote
                        ?? L("\(app.size(v.freeBytes)) is free. A scan shows what is safe to clear and what deserves a look."))
                } trailing: {
                    SBButton(app.edition == .appStore ? L("Scan your home folder") : L("Scan \(v.name)"), kind: .primary, size: .large) { app.startScan() }
                }
            },
            map: {
                TileMap(app.tiles([(v.usedBytes, .keep), (v.freeBytes, .free)]),
                        label: L("Disk map of \(v.name): \(app.size(v.usedBytes)) in use, \(app.size(v.freeBytes)) free"))
            },
            legend: [LegendItem(.keep, L("In use"), app.size(v.usedBytes)), LegendItem(.free, L("Free"), app.size(v.freeBytes))],
            left: {
                SmallPanelHeader(L("Space to clear"))
                waiting(true, .sparkle, L("System Junk"), L("Logs, app caches, browser caches, updater leftovers"))
                waiting(false, .archive, L("Large & Old Files"), L("Big files you have not opened in a long time"))
                DuplicatesRow()
            },
            right: {
                SmallPanelHeader(L("Also checked"))
                HealthRow(first: true, icon: .window, title: L("Applications"), detail: app.edition.has(.appUpdates) ? L("Updates, unused apps, leftovers") : L("Unused apps and leftovers"),
                          action: { app.selection = .applications }) {}
                HealthRow(first: false, icon: .power, title: L("Startup Items"), detail: L("What runs at login and in the background"),
                          action: { app.selection = .startup }) {}
                if app.edition.has(.malwareScan) {
                    HealthRow(first: false, icon: .shield, title: L("Protection"), detail: L("Known malware and suspicious launch items"),
                              action: { app.selection = .protection }) {}
                }
            },
            footer: {
                FooterBar(L("A full scan takes about a minute on this Mac. Scanning only reads; it changes nothing."), height: 68)
            })
    }

    private func waiting(_ first: Bool, _ icon: Icon, _ title: String, _ detail: String) -> some View {
        ClearRow(first: first, icon: icon, tone: .neutral, title: title, detail: detail) {
            StatusDot(.idle)
        } action: {
            Text("Not scanned").font(.sb(12)).foregroundStyle(t.ink3).padding(.trailing, 10)
        }
    }
}

// MARK: - Scanning

struct OverviewScanning: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        let v = app.volume
        let found = app.foundSoFar
        let examined = Int64(Double(v.usedBytes) * app.scanProgress)
        let keptSoFar = max(examined - found, 0)
        let pending = max(v.usedBytes - examined, 0)
        let areas = app.listedSections
        let left = areas.filter { status($0) != .done }.count
        OverviewLayout(
            tools: {},
            hero: {
                OverviewHero(eyebrow: L("Scanning \(v.name)")) {
                    BigFigure(number: app.gb(found), unit: ByteFormat.unit(.gb))
                    Tagline(text: L("found so far"))
                } sub: {
                    Text(app.currentActivity)
                        .font(.sbMono(12)).foregroundStyle(t.ink3).lineLimit(1).truncationMode(.middle)
                } trailing: {
                    progress
                }
            },
            map: {
                TileMap(app.tiles([(keptSoFar, .keep), (found, .safe), (pending, .pending), (v.freeBytes, .free)]),
                        sweeping: true,
                        label: L("Disk map while scanning: \(app.size(examined)) examined, \(app.size(found)) of it clearable, \(app.size(pending)) still to scan, \(app.size(v.freeBytes)) free"))
            },
            legend: [
                LegendItem(.keep, L("Examined"), app.size(examined)), LegendItem(.safe, L("Clearable so far"), app.size(found)),
                LegendItem(.pending, L("Still to scan"), app.size(pending)), LegendItem(.free, L("Free"), app.size(v.freeBytes)),
            ],
            left: {
                SmallPanelHeader(L("Space to clear"), trailing: L("\(left) of \(areas.count) areas left"))
                scanRow(true, app.systemJunk, .sparkle, L("System Junk"), busyText: L("Logs, app caches, browser caches, updater leftovers"))
                scanRow(false, app.largeFiles, .archive, L("Large & Old Files"), busyText: L("Waiting for the file index"))
                if areas.count > 2 {
                    scanRow(false, app.developer, .code, L("Developer"), busyText: L("Measuring build folders"))
                } else {
                    DuplicatesRow()
                }
            },
            right: {
                SmallPanelHeader(L("Also checked"))
                checkRow(true, app.applications, .window, L("Applications"))
                checkRow(false, app.startup, .power, L("Startup Items"))
                if app.edition.has(.malwareScan) {
                    checkRow(false, app.protection, .shield, L("Protection"))
                }
            },
            footer: {
                // What the weekly scan had to say stays on screen while Sauber looks again.
                FooterBar(app.scheduledScanNote ?? L("You can keep working. Sauber only reads during a scan."), height: 68) {
                    SBButton(L("Stop"), size: .large, icon: .stop) { app.stopScan() }
                }
            })
    }

    private var progress: some View {
        let pct = Int((app.scanProgress * 100).rounded())
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(pct)%").font(.sb(21, .semibold)).kerning(-0.42).tabular()
                Spacer(minLength: 0)
                if let s = app.secondsLeft {
                    Text(s >= 90 ? L("about \(Int((Double(s) / 60).rounded())) minutes left") : L("about \(s) seconds left"))
                        .font(.sb(11.5)).foregroundStyle(t.ink3)
                }
            }
            GeometryReader { geo in
                Capsule().fill(t.mark).frame(width: geo.size.width * app.scanProgress)
            }
            .frame(height: 5)
            .background(t.free, in: Capsule())
        }
        .frame(width: 220)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scan progress")
        .accessibilityValue("\(pct) percent")
    }

    private func status(_ m: any SectionModel) -> StatusDot.Kind {
        if app.context.isDemo {
            return switch app.demoScan.step(of: m.section) {
            case .waiting: .idle
            case .running: .busy
            case .finished: .done
            }
        }
        return switch m.phase {
        case .ready, .failed: .done
        case .scanning: .busy
        case .idle: .idle
        }
    }

    private func scanRow(
        _ first: Bool, _ m: any CleaningSectionModel, _ icon: Icon, _ title: String, busyText: String
    ) -> some View {
        let kind = status(m)
        let live: String = switch m.phase {
        case .ready: app.size(m.totals.foundBytes)
        case .scanning: m.totals.foundBytes > 0 ? L("\(app.size(m.totals.foundBytes)) so far") : L("Scanning")
        case .idle: L("Queued")
        case .failed: L("Could not scan")
        }
        let right = if !app.context.isDemo {
            live
        } else {
            switch kind {
            case .idle: L("Queued")
            case .busy: m.section == .systemJunk ? L("\(app.size(app.foundSoFar)) so far") : L("Scanning")
            case .done: app.size(m.totals.foundBytes)
            }
        }
        return ClearRow(first: first, icon: icon, tone: kind == .idle ? .neutral : .accent, title: title, detail: busyText) {
            StatusDot(kind)
        } action: {
            Text(right).font(.sb(12)).foregroundStyle(t.ink2).tabular().padding(.trailing, 10)
        }
    }

    private func checkRow(_ first: Bool, _ m: any SectionModel, _ icon: Icon, _ title: String) -> some View {
        let kind = status(m)
        let live: String = switch m.phase {
        case .ready: m.headline
        case .scanning(let what): what.isEmpty ? L("Checking") : what
        case .idle: L("Queued")
        case .failed(let why): why
        }
        let detail = if !app.context.isDemo {
            live
        } else {
            switch kind {
            case .idle: L("Queued")
            case .busy: m.section == .applications ? L("Reading \(58) apps") : L("Checking")
            case .done: m.headline
            }
        }
        return HealthRow(first: first, icon: icon, title: title, detail: detail, action: { app.selection = m.section }) {
            if kind != .idle { StatusDot(kind) }
        }
    }
}

// MARK: - Results

struct OverviewResults: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    @State private var confirmsData = false

    var body: some View {
        let v = app.volume
        let cleaning = app.phase == .cleaning
        OverviewLayout(
            tools: {
                SBButton(L("Rescan"), icon: .refresh) { app.startScan() }.disabled(cleaning)
            },
            hero: {
                OverviewHero(eyebrow: "\(v.name) · " + L("scanned \(Fmt.ago(app.lastScan))")) {
                    BigFigure(number: app.gb(app.safeBytes), unit: ByteFormat.unit(.gb))
                    Tagline(text: L("safe to clear"))
                } sub: {
                    HeroSentence(text: sentence)
                } trailing: {
                    BeforeAfter(beforeLabel: L("Free now"), before: app.size(v.freeBytes),
                                afterLabel: L("After cleaning"), after: app.size(app.freeAfterCleaning))
                }
            },
            map: {
                TileMap(app.tiles([(app.keepBytes, .keep), (app.reviewBytes, .review), (app.safeBytes, .safe), (v.freeBytes, .free)]),
                        label: L("Disk map of \(v.name): \(app.size(app.keepBytes)) to keep, \(app.size(app.reviewBytes)) worth a look, \(app.size(app.safeBytes)) safe to clear, \(app.size(v.freeBytes)) free"))
            },
            legend: [
                LegendItem(.keep, L("Keep"), app.size(app.keepBytes)), LegendItem(.review, L("Worth a look"), app.size(app.reviewBytes)),
                LegendItem(.safe, L("Safe to clear"), app.size(app.safeBytes)), LegendItem(.free, L("Free"), app.size(v.freeBytes)),
            ],
            left: {
                SmallPanelHeader(L("Space to clear"), trailing: L("\(app.size(app.safeBytes)) selected"))
                let areas = app.listedSections
                ForEach(Array(areas.enumerated()), id: \.element.section) { index, m in
                    foundRow(index == 0, m)
                }
                if areas.count < 3 { DuplicatesRow() }
            },
            right: {
                SmallPanelHeader(L("Also checked"))
                health(true, app.applications, .window, L("Applications"))
                health(false, app.startup, .power, L("Startup Items"))
                if app.edition.has(.malwareScan) {
                    health(false, app.protection, app.protection.attention?.tone == .accent ? .shieldCheck : .shield, L("Protection"))
                }
            },
            footer: {
                FooterBar(footerNote, height: 68) {
                    SBButton(L("Review everything"), size: .large) { app.selection = app.listedSections.first?.section ?? .systemJunk }.disabled(cleaning)
                    if cleaning {
                        HStack(spacing: 10) { Spinner(size: 16); Text("Cleaning").font(.sb(14, .semibold)) }
                            .padding(.horizontal, 22).frame(height: 40)
                    } else {
                        SBButton(L("Clean \(app.size(app.safeBytes))"), kind: .primary, size: .large) {
                            if app.selectedRowsHoldingData.isEmpty {
                                Task { await app.cleanSelected() }
                            } else {
                                confirmsData = true
                            }
                        }
                        .disabled(!app.canClean)
                    }
                }
            })
            // The same question as on the Developer screen, where these rows were ticked.
            .confirmationDialog(AppModel.dataQuestion, isPresented: $confirmsData, titleVisibility: .visible) {
                Button("Clean \(app.size(app.safeBytes))", role: .destructive) {
                    Task { await app.cleanSelected(includingData: true) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(app.dataWarning)
            }
    }

    private var sentence: String {
        // The weekly scan ran after this list was made.
        if let note = app.scheduledScanNote { return note + Localization.gap + L("Rescan to see what is there now.") }
        return app.reviewBytes > 0
            ? L("Another \(app.size(app.reviewBytes)) is worth a look. Nothing is removed until you choose Clean.")
            : L("Nothing is removed until you choose Clean.")
    }

    private var footerNote: String {
        if app.phase == .cleaning { return L("Clearing \(app.cleanProgress?.title ?? "")…") }
        if let busy = app.sectionAtWork { return L("\(busy.title) is being scanned or cleaned. You can clean here when that is done.") }
        return app.cleanConsequence
    }

    private func foundRow(_ first: Bool, _ m: any CleaningSectionModel) -> some View {
        let title = m.section.title
        let (icon, detail): (Icon, String) = switch m.section {
        case .developer: (.code, app.developerDetail)
        case .systemJunk: (.sparkle, L("Logs, app caches, browser caches, updater leftovers"))
        default: (.archive, m.headline)
        }
        let state = m.selectionState
        let found = m.totals.foundBytes
        let sub: String = switch state {
        case .on: L("all of it")
        case .mixed: L("of \(app.size(found)) found")
        case .off: found > 0 ? L("your call") : L("nothing found")
        }
        return ClearRow(
            first: first, icon: icon, tone: state == .off ? .neutral : .accent, title: title, detail: detail,
            size: app.size(state == .off ? found : m.selectedBytes), sub: sub, strong: state != .off
        ) {
            SBCheckbox(state, label: L("Include \(title)")) { m.setAllSelected(state == .off) }
        } action: {
            SBRowLink { app.selection = m.section }
        }
    }

    private func health(_ first: Bool, _ m: any SectionModel, _ icon: Icon, _ title: String) -> some View {
        HealthRow(first: first, icon: icon, title: title, detail: m.headline, action: { app.selection = m.section }) {
            if m.section != .applications, let a = m.attention {
                Pill(a.text, tone: Tone(a.tone), icon: a.tone == .accent ? .check : nil)
            }
        }
    }
}

// MARK: - Cleaned

struct OverviewDone: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stillMoment) private var still
    @State private var hasEmptied = false

    /// How far the cleared tiles have emptied. They do that once, right after the clean, and
    /// not each time somebody comes back to this screen.
    private var emptied: Double {
        still?.emptied ?? (app.hasJustCleaned && !hasEmptied && !reduceMotion ? 0 : 1)
    }

    var body: some View {
        let v = app.volume
        let s = app.cleanSummary ?? .nothing
        let freed = s.freedBytes
        // What is in the Trash is still in use, and is drawn as cleared.
        let keep = max(v.usedBytes - app.reviewBytes - app.trashedBytes, 0)
        let remarks = s.remarks
        let ago = Fmt.ago(app.lastClean)
        OverviewLayout(
            tools: {},
            hero: {
                OverviewHero(eyebrow: L("Finished in \(max(Int(s.seconds.rounded()), 1)) seconds")) {
                    Text("Sauber\(Text(".").foregroundStyle(t.accentText))")
                        .font(.sb(60, .semibold)).kerning(-2.4).lineLimit(1).fixedSize()
                    Tagline(text: L("\(app.size(freed)) cleared"))
                } sub: {
                    // What was left alone matters more than where the rest went: that is at the foot then.
                    HeroSentence(text: L("\(s.removedItems) items removed.") + Localization.gap + (remarks ?? app.cleanedWhereTo))
                        // A tool's own words can be longer than the two lines there are.
                        .help(remarks ?? "")
                } trailing: {
                    BeforeAfter(beforeLabel: L("Free before"), before: app.size(app.freeBeforeClean),
                                afterLabel: L("Free now"), after: app.size(v.freeBytes))
                }
            },
            map: {
                TileMap(app.tiles([(keep, .keep), (app.reviewBytes, .review), (freed, .freed), (app.freeBeforeClean, .free)]),
                        emptied: emptied,
                        label: L("Disk map after cleaning: \(app.size(keep)) kept, \(app.size(app.reviewBytes)) still worth a look, \(app.size(freed)) cleared \(ago), \(app.size(app.freeBeforeClean)) already free"))
            },
            legend: [
                LegendItem(.keep, L("Keep"), app.size(keep)), LegendItem(.review, L("Worth a look"), app.size(app.reviewBytes)),
                LegendItem(.freed, L("Cleared \(ago)"), app.size(freed)), LegendItem(.free, L("Free before"), app.size(app.freeBeforeClean)),
            ],
            left: {
                SmallPanelHeader(L("Cleared"), trailing: app.size(freed))
                // The sections something was cleared in. With none, the one people know.
                let went = [SectionID.developer, .systemJunk, .largeFiles].filter { s.freed(in: $0) > 0 || s.items(in: $0) > 0 }
                ForEach(Array((went.isEmpty ? [.systemJunk] : went).enumerated()), id: \.element) { index, section in
                    cleared(index == 0, section, s)
                }
                // There is room for three rows.
                if went.count < 3 {
                    ClearRow(first: false, icon: .doc, tone: .neutral, title: L("Cleaning log"),
                             detail: L("Every path removed, with sizes, kept for \(app.settings.value.logRetentionDays) days")) {
                        StatusDot(.idle)
                    } action: {
                        SBRowLink(L("Open")) { app.selection = .maintenance }
                    }
                }
                if went.count < 2 { DuplicatesRow() }
            },
            right: {
                SmallPanelHeader(L("Next"))
                let more = max(app.developerFoundBeforeClean - s.freed(in: .developer), 0)
                if more > 0 {
                    HealthRow(first: true, icon: .code, title: L("\(app.size(more)) more in Developer"),
                              detail: L("Fresh build folders and idle container disks"), action: { app.selection = .developer }) {}
                }
                HealthRow(first: more <= 0, icon: .archive, title: L("\(app.size(app.largeFiles.totals.foundBytes)) in Large & Old Files"),
                          detail: L("\(app.largeFiles.totals.items) files waiting for your call"),
                          action: { app.selection = .largeFiles }) {}
                if more <= 0 {
                    HealthRow(first: false, icon: .window, title: L("Applications"), detail: app.applications.headline,
                              action: { app.selection = .applications }) {}
                }
                if app.edition.has(.weeklyScan) {
                    HealthRow(first: false, icon: .calendar, title: L("Scan every week"), detail: scheduleText,
                              action: { app.openSettings(.schedule) }) {
                        Pill(app.settings.value.weeklyScan ? L("On") : L("Off"), tone: app.settings.value.weeklyScan ? .accent : .neutral)
                    }
                }
            },
            footer: {
                FooterBar(remarks == nil || s.removedItems == 0
                    ? L("Sauber never empties the Trash or deletes your documents on its own.") : app.cleanedWhereTo, height: 68) {
                    SBButton(L("Scan again"), size: .large, icon: .refresh) { app.finishClean() }
                    SBButton(L("Done"), kind: .primary, size: .large) { app.finishClean() }
                }
            })
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9)) { hasEmptied = true }
            }
    }

    private var scheduleText: String {
        let s = app.settings.value
        let days = [L("Sundays"), L("Mondays"), L("Tuesdays"), L("Wednesdays"), L("Thursdays"), L("Fridays"), L("Saturdays")]
        let day = days[min(max(s.scheduleWeekday - 1, 0), 6)]
        let time = String(format: "%02d:00", s.scheduleHour)
        return s.afterScheduledScan == .reportOnly ? L("\(day) at \(time), report only") : L("\(day) at \(time), clears what is safe")
    }

    private func cleared(_ first: Bool, _ section: SectionID, _ s: CleanSummary) -> some View {
        let bytes = s.freed(in: section)
        let (icon, detail): (Icon, String) = switch section {
        case .developer: (.code, app.developerDetail)
        case .systemJunk: (.sparkle, L("Logs, app caches, browser caches, updater leftovers"))
        default: (.archive, L("Moved to the Trash"))
        }
        return ClearRow(first: first, icon: icon, tone: bytes > 0 ? .accent : .neutral, title: section.title, detail: detail,
                        size: app.size(bytes), sub: L("\(s.items(in: section)) items")) {
            StatusDot(bytes > 0 ? .done : .idle)
        } action: {
            Color.clear.frame(width: 8)
        }
    }
}
