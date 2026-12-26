import Foundation

/// The home folder of the sample data: one of an ordinary Mac, and one of a developer's.
enum DiskMapDemo {
    /// The home folder of `SystemEnvironment.demo()`.
    private static let homePath = "/Users/you"

    private static let staleBuild = L("A build folder in a project that has not changed for \(30) days. The next build makes it again.")
    private static let freshBuild =
        L("A build folder in a project you worked on in the last \(30) days. It can be rebuilt, but the next build takes longer.")
    private static let stalePackages = L("Packages of a project that has not changed for \(30) days. The next install downloads them again.")
    private static let freshPackages =
        L("Packages of a project you worked on in the last \(30) days. They can be installed again, but that takes a while.")
    private static let staleEnvironment =
        L("The Python environment of a project that has not changed for \(30) days. It can be created again from the project's requirements.")
    private static let freshEnvironment =
        L("The Python environment of a project you worked on in the last \(30) days. It can be created again, but that takes a while.")

    /// 358.7 GB of photos, films, music and apps' data. What is safe to clear and what is
    /// worth a look is what System Junk and Large & Old Files find.
    static func tree() -> DiskMapNode {
        identified(folder(L("Home"), "", [
            part("Pictures", 118.6, .keep, "Pictures", .folder),
            folder("Library", "Library", [
                part("Caches", 25.3, .safe, "Library/Caches", .folder, .systemJunk,
                     L("Caches hold copies of things apps can fetch or work out again. Apps rebuild what they need.")),
                part("Application Support", 22.8, .keep, "Library/Application Support", .folder),
                part("Containers", 17.9, .keep, "Library/Containers", .folder),
                part("Mail", 9.6, .keep, "Library/Mail", .folder),
                part("Messages", 8.1, .keep, "Library/Messages", .folder),
                part("Logs", 2.4, .safe, "Library/Logs", .folder, .systemJunk,
                     L("Logs record what apps did. Apps start new ones the next time they run.")),
                part("", 3.2, .keep, "Library"),
            ]),
            folder("Movies", "Movies", [
                part("Family Videos", 34.2, .keep, "Movies/Family Videos", .folder),
                part("", 24.4, .keep, "Movies"),
                part(L("Old videos"), 13.3, .review, "Movies", .part, .largeFiles,
                     L("Large files you have not opened or changed for a year.")),
            ]),
            folder("Documents", "Documents", [
                part("", 27.3, .keep, "Documents"),
                part(L("Old files"), 6.9, .review, "Documents", .part, .largeFiles,
                     L("Large files you have not opened or changed for a year.")),
            ]),
            part("Music", 21.5, .keep, "Music", .folder),
            folder("Downloads", "Downloads", [
                part("", 9.8, .keep, "Downloads"),
                part(L("Old installers"), 4.4, .review, "Downloads", .part, .largeFiles,
                     L("Large files you have not opened for a year. Installers can usually be downloaded again.")),
            ]),
            part("Desktop", 6.4, .keep, "Desktop", .folder),
            smaller(6, "", [part("", 2.6, .keep, "")]),
        ]), parent: "")
    }

    static func developerTree() -> DiskMapNode {
        let projects = "Projects"
        let tree = folder(L("Home"), "", [
            folder("Projects", projects, [
                project("atlas", 27.6, [
                    part("target", 16.7, .review, "\(projects)/atlas/target", .folder, .developer, freshBuild),
                    part("node_modules", 14.0, .review, "\(projects)/atlas/node_modules", .folder, .developer, freshPackages),
                ]),
                project("harbor-api", 22.0, [
                    part("target", 22.9, .safe, "\(projects)/harbor-api/target", .folder, .developer, staleBuild),
                ]),
                project("trail-finder", 21.6, [
                    part("node_modules", 15.6, .safe, "\(projects)/trail-finder/node_modules", .folder, .developer, stalePackages),
                ]),
                project("star-printer", 19.0, [
                    part("build", 10.6, .review, "\(projects)/star-printer/build", .folder, .developer, freshBuild),
                ]),
                project("fieldkit", 12.1, [
                    part("node_modules", 6.8, .safe, "\(projects)/fieldkit/node_modules", .folder, .developer, stalePackages),
                    part(".venv", 4.5, .safe, "\(projects)/fieldkit/.venv", .folder, .developer, staleEnvironment),
                ]),
                project("ledger-sync", 13.5, [
                    part(".venv", 5.3, .review, "\(projects)/ledger-sync/.venv", .folder, .developer, freshEnvironment),
                ]),
                part("tidewater", 14.1, .keep, "\(projects)/tidewater", .folder),
                smaller(34, projects, [
                    part(L("\(34) smaller"), 17.5, .keep, projects),
                    part("build", 7.8, .safe, projects, .part, .developer, staleBuild),
                ]),
            ]),
            folder("Library", "Library", [
                folder("Developer", "Library/Developer", folders: 3, [
                    part(L("Old simulators"), 28.9, .safe, "Library/Developer/CoreSimulator/Devices", .part, .developer,
                         L("Simulators that have not been started for \(60) days. Xcode can create them again.")),
                    part(L("Simulators"), 17.3, .keep, "Library/Developer/CoreSimulator/Devices"),
                    part("DerivedData", 7.4, .safe, "Library/Developer/Xcode/DerivedData", .folder, .developer,
                         L("Build products and indexes. Xcode makes them again when you open a project.")),
                    part(L("Old device support"), 6.4, .safe, "Library/Developer/Xcode/iOS DeviceSupport", .part, .developer,
                         L("Symbols for an older system version. Xcode copies them again when a device with that version is connected.")),
                    part(L("Device support"), 6.4, .keep, "Library/Developer/Xcode/iOS DeviceSupport"),
                ]),
                part("Application Support", 28.7, .keep, "Library/Application Support", .folder),
                part("Caches", 22.3, .safe, "Library/Caches", .folder, .systemJunk,
                     L("Caches hold copies of things apps can fetch or work out again. Apps rebuild what they need.")),
                part("Containers", 14.2, .keep, "Library/Containers", .folder),
                part("Logs", 8.4, .safe, "Library/Logs", .folder, .systemJunk,
                     L("Logs record what apps did. Apps start new ones the next time they run.")),
                part("Mail", 6.1, .keep, "Library/Mail", .folder),
                part("", 2.8, .keep, "Library"),
            ]),
            folder(".colima", ".colima", [
                part(L("Running profiles"), 45.9, .keep, ".colima/_lima"),
                part(L("Stopped profiles"), 15.9, .review, ".colima/_lima", .part, .developer,
                     L("Colima profiles that are not running. Their disks hold those profiles' images, containers and volumes.")),
            ]),
            folder("Movies", "Movies", [
                part("", 39.2, .keep, "Movies"),
                part(L("Old recordings"), 9.1, .review, "Movies", .part, .largeFiles,
                     L("Large files you have not opened or changed for a year.")),
            ]),
            folder("Documents", "Documents", [
                part("", 39.6, .keep, "Documents"),
                part("", 2.1, .review, "Documents", .part, .largeFiles, L("Large files you have not opened or changed for a year.")),
            ]),
            part("Pictures", 38.2, .keep, "Pictures", .folder),
            folder(".gradle", ".gradle", [
                part("caches", 25.8, .safe, ".gradle/caches", .folder, .developer,
                     L("Packages Gradle downloaded. The next build downloads them again.")),
                part("", 0.6, .keep, ".gradle"),
            ]),
            folder("Downloads", "Downloads", [
                part("", 13.7, .keep, "Downloads"),
                part(L("Old installers"), 11.2, .review, "Downloads", .part, .largeFiles,
                     L("Installers you have not opened for \(30) days. They can usually be downloaded again.")),
            ]),
            part(".android", 16.2, .keep, ".android", .folder),
            part("Music", 14.6, .keep, "Music", .folder),
            folder(".cache", ".cache", [
                part("uv", 9.4, .safe, ".cache/uv", .folder, .developer,
                     L("Packages uv downloaded. uv fetches them again when a project asks for them.")),
                part("", 1.6, .review, ".cache/huggingface", .folder, .developer,
                     L("Models you downloaded. They can be downloaded again, but that takes a while.")),
                part("", 1.3, .keep, ".cache"),
            ]),
            folder(".claude", ".claude", [
                part("", 8.4, .review, ".claude/projects", .folder, .developer,
                     L("The history of your sessions with an AI coding tool. Only you can tell whether you still need it.")),
                part("", 1.2, .safe, ".claude", .part, .developer, L("Caches and logs of an AI coding tool. The tool rebuilds what it needs.")),
            ]),
            smaller(20, "", [
                part("", 2.2, .keep, ""),
                part("", 5.5, .review, ""),
                part("", 0.7, .safe, ""),
            ]),
            part("Desktop", 3.9, .keep, "Desktop", .folder),
        ])
        return identified(tree, parent: "")
    }

    /// The ids of the block the picture shows selected: in Library, what can be cleared.
    static func selection(developer: Bool) -> [String] {
        [absolute("Library"), absolute(developer ? "Library/Developer" : "Library/Caches")]
    }

    // MARK: - Building blocks

    private static func absolute(_ relative: String) -> String {
        relative.isEmpty ? homePath : homePath + "/" + relative
    }

    /// The sizes are gigabytes with one decimal.
    private static func bytes(_ gigabytes: Double) -> Int64 {
        Int64((gigabytes * 10).rounded()) * 100_000_000
    }

    /// A block that is all in one state.
    private static func part(
        _ name: String, _ gigabytes: Double, _ state: SafetyState, _ relative: String,
        _ kind: DiskMapNode.Kind = .part, _ section: SectionID? = nil, _ reason: String? = nil
    ) -> DiskMapNode {
        DiskMapNode(
            id: "", name: name, path: absolute(relative), kind: kind, bytes: bytes(gigabytes), state: state,
            section: section, reason: reason)
    }

    /// A folder whose sizes are the sums of what is in it.
    private static func folder(
        _ name: String, _ relative: String, kind: DiskMapNode.Kind = .folder, folders: Int = 0, items: Int = 0,
        _ children: [DiskMapNode]
    ) -> DiskMapNode {
        var node = DiskMapNode(
            id: "", name: name, path: absolute(relative), kind: kind, children: DiskMapNode.largestFirst(children),
            folders: folders, itemCount: items)
        var sections = Set<SectionID>()
        for child in children {
            node.bytes += child.bytes
            node.keepBytes += child.keepBytes
            node.reviewBytes += child.reviewBytes
            node.safeBytes += child.safeBytes
            if child.clearableBytes > 0, let section = child.section { sections.insert(section) }
        }
        node.section = sections.count == 1 ? sections.first : nil
        return node
    }

    /// A project: its own files, and the build folders beside them.
    private static func project(_ name: String, _ own: Double, _ builds: [DiskMapNode]) -> DiskMapNode {
        folder(name, "Projects/\(name)", [part(name, own, .keep, "Projects/\(name)")] + builds)
    }

    private static func smaller(_ count: Int, _ relative: String, _ parts: [DiskMapNode]) -> DiskMapNode {
        folder(DiskMapNode.smallerName(count), relative, kind: .smaller, items: count, parts)
    }

    /// Gives every node its id: the path for folders, the parent's id and a number for the rest.
    private static func identified(_ node: DiskMapNode, parent: String, index: Int = 0) -> DiskMapNode {
        var node = node
        switch node.kind {
        case .folder, .file: node.id = node.path
        case .smaller, .part: node.id = "\(parent)#\(index)"
        }
        node.children = node.children.enumerated().map { identified($0.element, parent: node.id, index: $0.offset) }
        return node
    }
}
