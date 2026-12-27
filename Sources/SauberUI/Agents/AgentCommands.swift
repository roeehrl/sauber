import AppKit
import Foundation
import SauberCore

/// Everything an agent can have Sauber do, one entry each. A command ends in the same model
/// function as the button in the window, and says which in `covers`: a test compares that
/// with the functions there are.
enum AgentCommands {
    static let all: [AgentCommand] = scans + cleaning + files + apps + startup + maintenance + disk + protection + settings + other

    static func find(_ name: String) -> AgentCommand? { byName[name] }
    private static let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    /// The sections a scan can be about.
    static let scannable = SectionID.allCases.filter { $0 != .overview }.map(\.rawValue)

    static let plan = AgentParam("plan", .text, "The id of the preview to carry out.", required: true)

    // MARK: - Scans

    private static var scans: [AgentCommand] {
        [
        AgentCommand(
            "scan.start", .read,
            "Look at the disk again: the whole Mac, or one section. Answers with a job. A scan changes nothing.",
            [AgentParam("section", .choice(scannable), "Only this section. Leave it out for everything the Overview shows. duplicates, maintenance and diskMap are never part of that.")],
            covers: [
                "AppModel.startScan", "AppModel.finishClean", "SystemJunkModel.scan", "DeveloperModel.scan", "LargeFilesModel.scan",
                "DuplicatesModel.scan", "DuplicatesModel.startScan", "ApplicationsModel.scan", "StartupModel.scan",
                "MaintenanceModel.scan", "MaintenanceModel.refresh", "DiskMapModel.scan", "DiskMapModel.scanIfNeeded",
                "DiskMapModel.rescan", "ProtectionModel.scan", "ProtectionModel.refreshDeepScanStatus",
            ],
            shows: { call in AgentPlaceHint(call.text("section").flatMap(SectionID.init).map(AgentScreen.section) ?? .section(.overview)) }
        ) { call in
            let app = call.app
            guard let section = call.text("section").flatMap(SectionID.init), let model = app.model(for: section) else {
                return try await call.job("Scanning this Mac", shown: L("Scanning this Mac"), stop: { app.stopScan() }) {
                    app.startScan()
                    while app.phase == .scanning { try? await Task.sleep(for: .milliseconds(100)) }
                    return overviewFigures(app)
                }
            }
            return try await call.job("Scanning \(section.title)", shown: L("Scanning \(section.title)")) {
                // A scan that does nothing because one is under way counts once that ends.
                await AppModel.look(model)
                if case .failed(let why) = model.phase { throw AgentRefusal(.failed, why) }
                return sectionJSON(model, call.app.units)
            }
        },
        AgentCommand(
            "scan.stop", .read, "Stop the scan that is running, or a job you name.",
            [AgentParam("job", .text, "The job to stop. Leave it out to stop the scan of the whole Mac.")],
            covers: ["AppModel.stopScan", "DuplicatesModel.stopScan"]
        ) { call in
            if let id = call.text("job") {
                guard let job = call.service.jobs.find(id) else { throw AgentRefusal.notFound("There is no job \"\(id)\".") }
                call.service.jobs.stop(job)
                await call.service.jobs.wait(for: job, upTo: .seconds(5))
                return job.json
            }
            let was = call.app.phase == .scanning
            call.app.stopScan()
            if call.app.duplicates.phase.isScanning { call.app.duplicates.stopScan() }
            return ["stopped": .bool(was)]
        },
        AgentCommand(
            "scan.status", .read, "What is running, how far it is, and what each section found.",
            covers: ["AppModel.refreshVolume", "StatsModel.refreshTrash", "AccessModel.refresh", "AccessModel.probe", "AccessModel.refreshHelper"]
        ) { call in
            let app = call.app
            app.access.probe()
            await app.readVolume()
            return overviewFigures(app).adding(JSON.fields([
                "running": call.service.whatIsRunning.map { .string($0) }, "now": .text(call.service.activity),
                "jobs": .array(call.service.jobs.all.suffix(10).map(\.json)),
                "sections": .array(app.sections.map { sectionJSON($0, app.units) }),
            ]).object ?? [:])
        },
        AgentCommand(
            "findings.list", .read,
            "What the last scan found that can be cleaned, largest first: caches, build folders, logs, large and old files.",
            [
                AgentParam("section", .choice(["systemJunk", "developer", "largeFiles"]), "Only this section."),
                AgentParam("min_bytes", .integer, "Only what is at least this large."),
                AgentParam("safe_only", .flag, "Only what Sauber would clear by itself, because it is made or downloaded again."),
                AgentParam("search", .text, "Only what has these words in its title, kind or path."),
                .limit, .offset,
            ],
            covers: ["SystemJunkModel.select", "SystemJunkModel.canReveal"],
            shows: { call in AgentPlaceHint(call.text("section").flatMap(SectionID.init).map(AgentScreen.section) ?? .section(.overview)) }
        ) { call in
            let app = call.app
            let words = call.text("search")?.lowercased() ?? ""
            let found = app.agentFindings.filter { finding in
                (call.text("section").map { $0 == finding.section.rawValue } ?? true)
                    && finding.bytes >= Int64(call.number("min_bytes") ?? 0) && (!call.flag("safe_only") || finding.isSafe)
                    && (words.isEmpty || ([finding.title, finding.kind] + finding.paths).contains { $0.lowercased().contains(words) })
            }.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
            var out = call.page(found) { $0.json(app.units) }
            out["bytes"] = .int(found.reduce(0) { $0 + $1.bytes })
            let missing = app.cleaningSections.filter { model in
                model.phase == .idle && (call.text("section").map { $0 == model.section.rawValue } ?? true)
            }.map(\.section.title)
            if !missing.isEmpty { out["not_scanned"] = .string("\(missing.joined(separator: ", ")): run scan.start first.") }
            return .object(out)
        },
        AgentCommand(
            "findings.explain", .read,
            "One finding in full: what it is, the evidence, its paths, what removing it does and how it comes back.",
            [AgentParam("finding", .text, "The id from findings.list.", required: true)],
            shows: { call in
                call.text("finding").flatMap(AgentFinding.parts).map {
                    AgentPlaceHint(.section($0.section), ["row": $0.row], target: "row:\($0.row)")
                }
            }
        ) { call in
            let id = try call.required("finding")
            guard let finding = call.app.agentFindings.first(where: { $0.id == id }) else {
                throw AgentRefusal.notFound("Nothing is listed under \"\(id)\". It may have been removed, or a new scan may have changed the list. Call findings.list again.")
            }
            return finding.fullJSON(call.app.units)
        },
        ]
    }

    // MARK: - Cleaning

    private static var cleaning: [AgentCommand] {
        [
        AgentCommand(
            "clean.preview", .read,
            "Says exactly what cleaning these findings would remove. Removes nothing. The answer has a plan for clean.run.",
            [
                AgentParam("findings", .texts, "Ids from findings.list. For Developer, add \"#all\" to an id to take recent files too; without it only what has not been used for a while is taken."),
                AgentParam("everything_safe", .flag, "Also everything Sauber would clear by itself, because it is made or downloaded again."),
            ],
            shows: { _ in AgentPlaceHint(.section(.overview)) }
        ) { call in try preview(call) },
        AgentCommand(
            "clean.run", .danger,
            "Carry out a clean preview: remove exactly what it lists. Caches and build folders are deleted unless Settings sends them to the Trash.",
            [plan],
            covers: [
                "AppModel.cleanSelected", "SystemJunkModel.cleanSelected", "SystemJunkModel.clean", "DeveloperModel.cleanSelected",
                "DeveloperModel.clean", "LargeFilesModel.cleanSelected", "LargeFilesModel.clean",
            ],
            shows: { _ in AgentPlaceHint(.section(.overview)) }
        ) { call in
            try call.requireIdle()
            guard case .clean(let junk, let developer, let files) = try call.service.plans.take(call.required("plan"), for: "clean.run").work
            else { throw AgentRefusal(.stalePlan, "Make a new preview.") }
            let app = call.app
            return try await call.job("Cleaning", shown: L("Cleaning")) {
                var summary = CleanSummary()
                if !developer.isEmpty { summary.merge(await app.developer.clean(developer)) }
                if !junk.isEmpty, !Task.isCancelled { summary.merge(await app.systemJunk.clean(ids: junk)) }
                if !files.isEmpty, !Task.isCancelled { summary.merge(await app.largeFiles.clean(ids: files)) }
                await app.readVolume()
                return summary.json(app.units).adding(["free_bytes": .int(app.volume.freeBytes)])
            }
        },
        AgentCommand(
            "trash.status", .read, "How much is in the Trash. The answer has a plan for trash.empty.",
            covers: []
        ) { call in
            await call.app.stats.refreshTrash()
            guard let trash = call.app.stats.trash else {
                throw AgentRefusal(.unavailable, "macOS does not let Sauber look into the Trash. It needs Full Disk Access, which only the person can give, in System Settings, Privacy & Security.")
            }
            let plan = trash.isEmpty ? nil : try call.service.plans.make(.emptyTrash(trash))
            return .fields([
                "items": .count(trash.items), "bytes": .int(trash.bytes), "size": .string(ByteFormat.string(trash.bytes, units: call.app.units)),
                "oldest": .date(trash.oldest), "names": .strings(trash.names.sorted().prefix(30)), "plan": plan.map { .string($0.id) },
            ])
        },
        AgentCommand(
            "trash.empty", .danger, "Delete for good what trash.status listed. Nothing can bring it back.", [plan],
            covers: ["StatsModel.emptyTrash"]
        ) { call in
            try call.requireIdle()
            guard call.app.canEmptyTrash else { throw AgentRefusal(.busy, "Something is being moved to the Trash. Try again when it is done.") }
            guard case .emptyTrash(let seen) = try call.service.plans.take(call.required("plan"), for: "trash.empty").work
            else { throw AgentRefusal(.stalePlan, "Call trash.status again.") }
            let app = call.app
            return try await call.job("Emptying the Trash", shown: L("Emptying the Trash")) {
                await app.stats.emptyTrash(confirmed: seen)
                if let problem = app.stats.trashProblem { throw AgentRefusal(.failed, problem) }
                return ["deleted_items": .count(seen.items), "bytes": .int(seen.bytes), "size": .string(ByteFormat.string(seen.bytes, units: app.units))]
            }
        },
        AgentCommand(
            "trash.restorable", .read, "What Sauber moved to the Trash and can still put back where it was, newest first.",
            [AgentParam("search", .text, "Only what has this in its path."), .limit, .offset],
            covers: ["PutBackModel.refresh"]
        ) { call in
            await call.app.putBack.refresh()
            let words = call.text("search")?.lowercased() ?? ""
            let items = call.app.putBack.items.filter { words.isEmpty || $0.original.lowercased().contains(words) }
            return .object(call.page(items) { item in
                .fields([
                    "id": .string(item.id.uuidString), "path": .string(item.original), "bytes": .int(item.bytes),
                    "size": .string(ByteFormat.string(item.bytes, units: call.app.units)), "removed": .date(item.date),
                ])
            })
        },
        AgentCommand(
            "trash.put_back", .write, "Move things from the Trash back to where Sauber took them from.",
            [AgentParam("items", .texts, "Ids from trash.restorable.", required: true)],
            covers: ["PutBackModel.putBack"]
        ) { call in
            await call.app.putBack.refresh()
            let ids = Set(call.texts("items").compactMap { UUID(uuidString: $0) })
            guard !ids.isEmpty else { throw AgentRefusal.badRequest("Name at least one id from trash.restorable.") }
            let done = await call.app.putBack.putBack(ids)
            return .fields(["put_back": .strings(done.restored), "failed": done.problems.isEmpty ? nil : .strings(done.problems)])
        },
        ]
    }

    /// Turns finding ids into a plan and says what is in it.
    private static func preview(_ call: AgentCall) throws(AgentRefusal) -> JSON {
        let app = call.app
        let all = Dictionary(app.agentFindings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var junk = Set<String>(), developer: [String: DeveloperSelection] = [:], files = Set<String>()
        var listed: [String: AgentFinding] = [:]

        func rowID(_ finding: AgentFinding) -> String { finding.row }
        if call.flag("everything_safe") {
            for finding in all.values where finding.isSafe {
                listed[finding.id] = finding
                switch finding.section {
                case .systemJunk: junk.insert(rowID(finding))
                case .developer:
                    if let report = app.developer.report, let row = report.row(rowID(finding)) {
                        developer[row.id] = row.defaultSelection(scope: report.scope)
                    }
                default: break
                }
            }
        }
        for name in call.texts("findings") {
            let takesAll = name.hasSuffix("#all") && all[name] == nil
            let id = takesAll ? String(name.dropLast(4)) : name
            guard let finding = all[id] else {
                throw .notFound("Nothing is listed under \"\(id)\". Call findings.list again.")
            }
            if let why = finding.blocked { throw .init(.unavailable, "\(finding.title) cannot be removed: \(why). Leave it out.") }
            listed[id] = finding
            switch finding.section {
            case .systemJunk: junk.insert(rowID(finding))
            case .largeFiles: files.insert(rowID(finding))
            default:
                if !takesAll, finding.staleBytes == 0 {
                    throw .init(.unavailable, "Everything in \(finding.title) was used recently. To remove it anyway, name it as \"\(id)#all\".")
                }
                developer[rowID(finding)] = takesAll ? .all : .stale
            }
        }
        guard !listed.isEmpty else {
            throw .badRequest(app.phase == .ready ? "Nothing has been scanned yet. Run scan.start first." : "Name findings, or set everything_safe.")
        }
        let plan = try call.service.plans.make(.clean(junk: junk, developer: developer, files: files))

        func bytes(_ finding: AgentFinding) -> Int64 {
            guard finding.section == .developer, let row = app.developer.report?.row(rowID(finding)) else { return finding.bytes }
            return row.bytes(developer[row.id] ?? .nothing)
        }
        let rows = listed.values.sorted { (bytes($0), $1.id) > (bytes($1), $0.id) }
        let total = rows.reduce(Int64(0)) { $0 + bytes($1) }
        let withData = rows.filter(\.holdsData)
        var out = call.page(rows) { finding in
            .fields([
                "id": .string(finding.id), "title": .string(finding.title), "bytes": .int(bytes(finding)),
                "size": .string(ByteFormat.string(bytes(finding), units: app.units)),
                "what_happens": .text(finding.whatHappens), "holds_data": finding.holdsData ? true : nil,
                "goes_to": .string(finding.goesToTrash ? "the Trash" : "deleted"), "paths": .strings(finding.paths.prefix(5)),
                "more_paths": finding.paths.count > 5 ? .count(finding.paths.count - 5) : nil,
                "close_first": finding.openApps.isEmpty ? nil : .strings(finding.openApps),
            ])
        }
        out["plan"] = .string(plan.id)
        out["bytes"] = .int(total)
        out["size"] = .string(ByteFormat.string(total, units: app.units))
        if !withData.isEmpty {
            out["warning"] = .string("\(withData.count) of these hold data that nothing makes again: \(withData.prefix(5).map(\.title).joined(separator: ", ")). Ask the person before you run this.")
        }
        out["next"] = "Nothing was removed. To remove exactly this, run clean.run with this plan and confirm: true within ten minutes."
        return .object(out)
    }

    // MARK: - Words the commands share

    static func overviewFigures(_ app: AppModel) -> JSON {
        let volume = app.volume, units = app.units
        let safe = app.agentFindings.filter(\.isSafe).reduce(Int64(0)) { total, finding in
            guard finding.section == .developer, let report = app.developer.report, let row = report.row(finding.row) else { return total + finding.bytes }
            return total + row.bytes(row.defaultSelection(scope: report.scope))
        }
        return .fields([
            "state": .string(AgentWatched.word(app.phase)), "disk": .string(volume.name),
            "total_bytes": .int(volume.totalBytes), "free_bytes": .int(volume.freeBytes),
            "free": .string("\(ByteFormat.string(volume.freeBytes, units: units)) free of \(ByteFormat.string(volume.totalBytes, units: units))"),
            "last_scan": .date(app.lastScan), "safe_to_clear_bytes": app.lastScan == nil ? nil : .int(safe),
            "safe_to_clear": app.lastScan == nil ? nil : .string(ByteFormat.string(safe, units: units)),
        ])
    }

    static func sectionJSON(_ model: any SectionModel, _ units: ByteUnits) -> JSON {
        let state = switch model.phase {
        case .idle: "not scanned"
        case .scanning: "scanning"
        case .ready: "ready"
        case .failed(let why): "failed: \(why)"
        }
        let totals = model.totals
        return .fields([
            "section": .string(model.section.rawValue), "title": .string(model.section.title), "state": .string(state),
            "headline": .text(model.headline), "found_bytes": totals.foundBytes > 0 ? .int(totals.foundBytes) : nil,
            "found": totals.foundBytes > 0 ? .string(ByteFormat.string(totals.foundBytes, units: units)) : nil,
            "items": .count(totals.items), "attention": .text(model.attention?.text),
        ])
    }

    /// Refuses when a section has nothing to show yet.
    static func requireScan(_ model: any SectionModel) throws(AgentRefusal) {
        if model.phase.isScanning { throw .init(.busy, "\(model.section.title) is being scanned. Try again when it is done.") }
        guard model.phase == .ready else {
            throw .init(.unavailable, "\(model.section.title) has not been scanned. Run scan.start with section \"\(model.section.rawValue)\" first.")
        }
    }
}
