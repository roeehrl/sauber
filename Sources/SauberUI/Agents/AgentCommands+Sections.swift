import AppKit
import Foundation
import SauberCore

extension AgentCommands {
    // MARK: - Files and duplicates

    static var files: [AgentCommand] {
        [
        AgentCommand(
            "files.trash", .write,
            "Move large or old files that the scan found to the Trash. trash.put_back brings them back.",
            [AgentParam("findings", .texts, "Ids from findings.list, section largeFiles.", required: true)],
            covers: ["LargeFilesModel.moveSelectedToTrash"], shows: { _ in AgentPlaceHint(.section(.largeFiles)) }
        ) { call in
            let model = call.app.largeFiles
            try requireScan(model)
            let ids = Set(call.texts("findings").map { AgentFinding.parts($0)?.row ?? $0 })
            let known = Set(model.files.map(\.id))
            if let stranger = ids.first(where: { !known.contains($0) }) {
                throw AgentRefusal.notFound("\"\(stranger)\" is not among the files Sauber found. Only those can be moved.")
            }
            guard !ids.isEmpty else { throw AgentRefusal.badRequest("Name at least one file.") }
            return try await call.job("Moving \(Fmt.count(ids.count, "file")) to the Trash", shown: L("Moving \(ids.count) files to the Trash")) {
                await model.clean(ids: ids).json(call.app.units)
            }
        },
        AgentCommand(
            "duplicates.list", .read, "Sets of identical files or similar photos, with every copy and the one Sauber would keep.",
            [
                AgentParam("match", .choice(["exact", "similar"]), "Identical files (the default) or similar photos."),
                AgentParam("search", .text, "Only sets with this in a copy's path."), .limit, .offset,
            ],
            shows: { call in AgentPlaceHint(.section(.duplicates), ["tab": call.text("match") ?? "exact"]) }
        ) { call in
            let model = call.app.duplicates
            try requireScan(model)
            let words = call.text("search")?.lowercased() ?? "", rule = call.app.settings.value.keepDuplicate, units = call.app.units
            let sets = (call.text("match") == "similar" ? model.similarSets : model.exactSets)
                .filter { words.isEmpty || $0.copies.contains { $0.path.lowercased().contains(words) } }
            return .object(call.page(sets) { set in
                let kept = set.keeper(rule)?.id
                let spare = kept.map(set.defaultRemovals(keeping:)) ?? []
                return .fields([
                    "set": .string(set.id), "name": .string(set.name), "kind": .string(set.kindTitle), "detail": .text(set.detail),
                    "bytes_each": .int(set.eachBytes), "size_each": .string(ByteFormat.string(set.eachBytes, units: units)),
                    "frees_bytes": .int(set.frees(removing: spare)),
                    "copies": .array(set.copies.prefix(12).map { copy in
                        .fields(["path": .string(copy.path), "created": .date(copy.created), "keep": copy.id == kept ? true : nil, "part_of": .text(copy.partOf)])
                    }),
                    "more_copies": set.copies.count > 12 ? .count(set.copies.count - 12) : nil,
                ])
            })
        },
        AgentCommand(
            "duplicates.trash", .write,
            "Move copies to the Trash. One copy of every set always stays. trash.put_back brings them back.",
            [AgentParam("copies", .texts, "Paths of copies from duplicates.list.", required: true)],
            covers: ["DuplicatesModel.moveSelectedToTrash", "DuplicatesModel.move"], shows: { _ in AgentPlaceHint(.section(.duplicates)) }
        ) { call in
            let model = call.app.duplicates
            try requireScan(model)
            let ids = Set(call.texts("copies"))
            let known = Set((model.exactSets + model.similarSets).flatMap(\.copies).map(\.id))
            if let stranger = ids.first(where: { !known.contains($0) }) {
                throw AgentRefusal.notFound("\"\(stranger)\" is not among the copies Sauber found. Only those can be moved.")
            }
            guard !ids.isEmpty else { throw AgentRefusal.badRequest("Name at least one copy.") }
            return try await call.job("Moving \(Fmt.count(ids.count, "copy", "copies")) to the Trash", shown: L("Moving \(ids.count) copies to the Trash")) {
                let done = await model.move(copies: ids)
                return done.summary.json(call.app.units).adding(done.refused.isEmpty ? [:] : ["refused": .strings(done.refused)])
            }
        },
        ]
    }

    // MARK: - Applications

    private static let app = AgentParam("app", .text, "The id from apps.list.", required: true)

    static var apps: [AgentCommand] {
        [
        AgentCommand(
            "apps.list", .read, "Installed apps with their size, version and when they were last opened, largest first.",
            [
                AgentParam("only", .choice(["unused", "removable"]), "Only apps not opened for a long time, or only those that can be uninstalled."),
                AgentParam("search", .text, "Only apps with this in their name, maker or bundle identifier."), .limit, .offset,
            ],
            covers: ["ApplicationsModel.canReset"],
            shows: { call in AgentPlaceHint(.section(.applications), ["tab": call.text("only") == "unused" ? "unused" : "all"]) }
        ) { call in
            let model = call.app.applications
            try requireScan(model)
            let words = call.text("search")?.lowercased() ?? ""
            let found = model.apps.filter { app in
                (call.text("only") != "unused" || app.isUnused) && (call.text("only") != "removable" || app.isRemovable)
                    && (words.isEmpty || [app.name, app.vendor, app.bundleID].contains { $0.lowercased().contains(words) })
            }.sorted { ($0.totalBytes, $1.name) > ($1.totalBytes, $0.name) }
            return .object(call.page(found) { appJSON($0, call.app.units) })
        },
        AgentCommand(
            "apps.footprint", .read, "Everything one app has on the disk: itself, its data, caches, settings, with paths and sizes.", [app],
            shows: { call in call.text("app").map { AgentPlaceHint(.section(.applications), ["row": $0], target: "row:\($0)") } }
        ) { call in
            let found = try installed(call)
            return appJSON(found, call.app.units).adding([
                "parts": .array(found.parts.map { part in
                    .fields([
                        "part": .string(part.id), "title": .string(part.title), "kind": .string(part.kind.rawValue), "bytes": .int(part.bytes),
                        "size": .string(ByteFormat.string(part.bytes, units: call.app.units)), "paths": .strings(part.paths.prefix(10).map(\.path)),
                        "taken_by_default": .bool(part.selected && part.blocked == nil), "holds_data": part.holdsData ? true : nil,
                        "cannot_be_removed": .text(part.blocked), "evidence": .text(part.evidence),
                    ])
                }),
            ])
        },
        AgentCommand(
            "apps.leftovers", .read, "Files left behind by apps that are no longer installed.", [.limit, .offset],
            shows: { _ in AgentPlaceHint(.section(.applications), ["tab": "leftovers"]) }
        ) { call in
            let model = call.app.applications
            try requireScan(model)
            return .object(call.page(model.leftovers.sorted { $0.bytes > $1.bytes }) { item in
                .fields([
                    "leftover": .string(item.id), "name": .string(item.name), "bytes": .int(item.bytes),
                    "size": .string(ByteFormat.string(item.bytes, units: call.app.units)), "last_changed": .date(item.lastChanged),
                    "paths": .strings(item.places.prefix(8).map(\.url.path)),
                ])
            })
        },
        AgentCommand(
            "apps.updates", .read, "Installed apps with a newer version, and how each is updated.", [.limit, .offset],
            covers: ["ApplicationsModel.updateActionTitle"], shows: { _ in AgentPlaceHint(.section(.applications), ["tab": "updates"]) }
        ) { call in
            let model = call.app.applications
            try requireScan(model)
            return .object(call.page(model.apps.compactMap { app in app.update.update.map { (app, $0) } }) { app, update in
                .fields([
                    "app": .string(app.id), "name": .string(update.name), "installed": .string(update.installedVersion),
                    "available": .string(update.availableVersion), "through": .string(update.channel.label), "how": .string(howToUpdate(update)),
                ])
            })
        },
        AgentCommand(
            "apps.preview", .read,
            "Says exactly what uninstalling or resetting apps, or removing leftovers, would move to the Trash. Removes nothing. The answer has a plan.",
            [
                AgentParam("action", .choice(["uninstall", "reset", "remove_leftovers"]), "uninstall takes the app and its data; reset takes the data and leaves the app.", required: true),
                AgentParam("ids", .texts, "App ids from apps.list, or leftover ids from apps.leftovers. One app for a reset.", required: true),
                AgentParam("parts", .texts, "For one app: only these parts from apps.footprint. The app itself is always part of an uninstall."),
            ],
            covers: ["ApplicationsModel.askToUninstallSelected", "ApplicationsModel.askToUninstall", "ApplicationsModel.askToReset",
                     "ApplicationsModel.askToRemoveSelectedLeftovers", "ApplicationsModel.askToRemove", "ApplicationsModel.question"],
            shows: { call in
                AgentPlaceHint(.section(.applications), call.text("action") == "remove_leftovers" ? ["tab": "leftovers"] : call.texts("ids").first.map { ["row": $0] } ?? [:])
            }
        ) { call in try previewApps(call) },
        AgentCommand(
            "apps.uninstall", .danger, "Carry out an uninstall preview. Everything it lists goes to the Trash.", [plan],
            covers: ["ApplicationsModel.uninstall", "ApplicationsModel.confirm"], shows: { _ in AgentPlaceHint(.section(.applications)) }
        ) { call in
            try call.requireIdle()
            guard case .uninstall(let wanted) = try call.service.plans.take(call.required("plan"), for: "apps.uninstall").work else { throw AgentRefusal(.stalePlan, "Make a new preview.") }
            return try await call.job("Uninstalling \(Fmt.count(wanted.count, "app"))", shown: L("Uninstalling \(wanted.count) apps")) {
                try finished(await call.app.applications.uninstall(wanted), "uninstalled", call.app.units)
            }
        },
        AgentCommand(
            "apps.reset", .danger, "Carry out a reset preview: an app's data goes to the Trash and the app stays.", [plan],
            covers: ["ApplicationsModel.reset"], shows: { _ in AgentPlaceHint(.section(.applications)) }
        ) { call in
            try call.requireIdle()
            guard case .reset(let id, let parts) = try call.service.plans.take(call.required("plan"), for: "apps.reset").work else { throw AgentRefusal(.stalePlan, "Make a new preview.") }
            return try await call.job("Resetting an app", shown: L("Resetting an app")) {
                try finished(await call.app.applications.reset(id, parts: parts), "removed_parts", call.app.units)
            }
        },
        AgentCommand(
            "apps.remove_leftovers", .danger, "Carry out a leftovers preview. Everything it lists goes to the Trash.", [plan],
            covers: ["ApplicationsModel.removeLeftovers"], shows: { _ in AgentPlaceHint(.section(.applications), ["tab": "leftovers"]) }
        ) { call in
            try call.requireIdle()
            guard case .leftovers(let ids) = try call.service.plans.take(call.required("plan"), for: "apps.remove_leftovers").work else { throw AgentRefusal(.stalePlan, "Make a new preview.") }
            return try await call.job("Removing \(Fmt.count(ids.count, "leftover"))", shown: L("Removing \(ids.count) leftovers")) {
                try finished(await call.app.applications.removeLeftovers(ids), "removed", call.app.units)
            }
        },
        AgentCommand(
            "apps.update", .danger,
            "Start an app's update the way the app takes them: opens the app or the App Store in front of the person. For Homebrew it only answers with the command to run.",
            [app], covers: ["ApplicationsModel.startUpdate"], shows: { _ in AgentPlaceHint(.section(.applications), ["tab": "updates"]) }
        ) { call in
            let found = try installed(call)
            guard let update = found.update.update else { throw AgentRefusal(.unavailable, "\(found.name) has no newer version that Sauber knows of.") }
            // The button copies the command. The person's clipboard is theirs, so an agent gets it as text.
            if case .brew(let command) = update.action { return ["run_in_terminal": .string(command), "opened": false] }
            call.app.applications.startUpdate(update)
            return ["opened": true, "how": .string(howToUpdate(update))]
        },
        ]
    }

    private static func howToUpdate(_ update: AppUpdate) -> String {
        switch update.action {
        case .openApp: "Open \(update.name); it offers the update itself or has Check for Updates in its menu"
        case .appStore: "In the App Store"
        case .brew(let command): "Run in Terminal: \(command)"
        }
    }

    private static func installed(_ call: AgentCall) throws(AgentRefusal) -> InstalledApp {
        let model = call.app.applications
        try requireScan(model)
        let id = try call.required("app")
        guard let found = model.report?.app(id) else { throw .notFound("There is no app \"\(id)\". apps.list has the ids.") }
        return found
    }

    private static func appJSON(_ app: InstalledApp, _ units: ByteUnits) -> JSON {
        .fields([
            "app": .string(app.id), "name": .string(app.name), "version": .text(app.version), "maker": .text(app.vendor),
            "bytes": .int(app.totalBytes), "size": .string(ByteFormat.string(app.totalBytes, units: units)), "data_bytes": .int(app.dataBytes),
            "last_opened": .date(app.lastOpened), "unused": app.isUnused ? true : nil, "running": app.isRunning ? true : nil,
            "cannot_be_removed": .text(app.protection), "newer_version": .text(app.update.update?.availableVersion),
        ])
    }

    private static func finished(_ done: ApplicationsModel.Done, _ word: String, _ units: ByteUnits) throws(AgentRefusal) -> JSON {
        guard !done.gone.isEmpty else {
            throw .init(.failed, done.problems.isEmpty ? "Nothing was removed." : done.problems.joined(separator: " "))
        }
        return .fields([
            .init(stringLiteral: word): .strings(done.gone.sorted()), "bytes": .int(done.bytes),
            "size": .string(ByteFormat.string(done.bytes, units: units)), "problems": done.problems.isEmpty ? nil : .strings(done.problems),
            "undo": "All of it is in the Trash. trash.put_back brings it back.",
        ])
    }

    private static func previewApps(_ call: AgentCall) throws(AgentRefusal) -> JSON {
        let model = call.app.applications, units = call.app.units
        try requireScan(model)
        let ids = call.texts("ids")
        guard !ids.isEmpty else { throw .badRequest("Name at least one id.") }
        let action = try call.required("action")
        if action == "remove_leftovers" {
            let found = model.leftovers.filter { ids.contains($0.id) }
            guard found.count == Set(ids).count else { throw .notFound("One of these is not among the leftovers. apps.leftovers has the ids.") }
            let plan = try call.service.plans.make(.leftovers(found.map(\.id)))
            let bytes = found.reduce(Int64(0)) { $0 + $1.bytes }
            return .fields([
                "plan": .string(plan.id), "bytes": .int(bytes), "size": .string(ByteFormat.string(bytes, units: units)),
                "leftovers": .array(found.prefix(50).map { ["name": .string($0.name), "bytes": .int($0.bytes), "paths": .strings($0.places.prefix(8).map(\.url.path))] }),
                "next": next(plan),
            ])
        }

        let named = Set(call.texts("parts"))
        if !named.isEmpty, ids.count > 1 { throw .badRequest("parts goes with one app.") }
        if action == "reset", ids.count > 1 { throw .badRequest("Reset one app at a time.") }
        var wanted: [(id: String, parts: Set<String>)] = [], rows: [JSON] = [], total: Int64 = 0
        for id in ids {
            guard let app = model.report?.app(id) else { throw .notFound("There is no app \"\(id)\". apps.list has the ids.") }
            guard app.isRemovable else {
                throw .init(.unavailable, app.isRunning ? "\(app.name) is open. Ask the person to quit it first." : "\(app.name) cannot be changed: \(app.protection ?? "it is protected").")
            }
            if let stranger = named.first(where: { name in !app.parts.contains { $0.id == name } }) {
                throw .notFound("\(app.name) has no part \"\(stranger)\". apps.footprint lists them.")
            }
            let taken = app.parts.filter { part in
                guard part.blocked == nil else { return false }
                if action == "reset", !part.isAppData { return false }
                if action == "uninstall", part.kind == .bundle { return true }
                return named.isEmpty ? part.selected : named.contains(part.id)
            }
            guard !taken.isEmpty else { throw .init(.unavailable, "\(app.name) has no data that can be removed.") }
            wanted.append((app.id, Set(taken.map(\.id))))
            total += taken.reduce(0) { $0 + $1.bytes }
            rows.append([
                "app": .string(app.id), "name": .string(app.name),
                "takes": .array(taken.map { part in
                    .fields(["title": .string(part.title), "bytes": .int(part.bytes), "holds_data": part.holdsData ? true : nil, "paths": .strings(part.paths.prefix(8).map(\.path))])
                }),
                "leaves": .strings(app.parts.filter { part in !taken.contains { $0.id == part.id } }.map(\.title)),
            ])
        }
        let plan = try call.service.plans.make(action == "reset" ? .reset(id: wanted[0].id, parts: wanted[0].parts) : .uninstall(wanted))
        return [
            "plan": .string(plan.id), "apps": .array(rows), "bytes": .int(total), "size": .string(ByteFormat.string(total, units: units)),
            "next": next(plan),
        ]
    }

    private static func next(_ plan: AgentPlan) -> JSON {
        .string("Nothing was removed. To remove exactly this, run \(plan.command) with this plan and confirm: true within ten minutes.")
    }

    // MARK: - Startup items

    private static let item = AgentParam("item", .text, "The id from startup.list.", required: true)

    static var startup: [AgentCommand] {
        [
        AgentCommand(
            "startup.list", .read, "What runs without being asked: login items, background agents and daemons, and what each is.",
            [
                AgentParam("search", .text, "Only items with this in their name, maker or path."),
                AgentParam("only", .choice(["new", "on", "off"]), "Only new ones, or only those that are on or off."), .limit, .offset,
            ],
            covers: ["StartupModel.select"], shows: { _ in AgentPlaceHint(.section(.startup)) }
        ) { call in
            let model = call.app.startup
            try requireScan(model)
            let words = call.text("search")?.lowercased() ?? ""
            let items = (model.report?.items ?? []).filter { item in
                let fits = switch call.text("only") {
                case "new": item.isNew
                case "on": item.isOn
                case "off": !item.isOn
                default: true
                }
                return fits && (words.isEmpty || [item.name, item.vendor, item.label, item.displayPath].contains { $0.lowercased().contains(words) })
            }
            return .object(call.page(items) { item in
                .fields([
                    "item": .string(item.id), "name": .string(item.name), "maker": .text(item.vendor), "kind": .string(item.kind.title),
                    "on": .bool(item.isOn), "new": item.isNew ? true : nil, "running": item.isRunning ? true : nil, "runs": .text(item.runs),
                    "ld_manager": model.ldManager == nil ? nil : .text(LDManager.link(to: item)?.absoluteString),
                    "when": .text(item.when), "what_it_is": .text(item.read), "path": .text(item.path), "added": .date(item.added),
                    "can_change": .bool(item.control == .launchctl || item.control == .helper), "can_remove": .bool(item.canRemove),
                ])
            })
        },
        AgentCommand(
            "startup.set_enabled", .write, "Turn a startup item on or off.", [item, AgentParam("on", .flag, "On or off.", required: true)],
            covers: ["StartupModel.setEnabled", "StartupModel.change"],
            shows: { call in call.text("item").map { AgentPlaceHint(.section(.startup), ["row": $0], target: "row:\($0)") } }
        ) { call in
            let found = try startupItem(call)
            guard found.isOn != call.flag("on") else { return ["changed": false, "on": .bool(found.isOn)] }
            return try said(await call.app.startup.change(found.id, call.flag("on")))
        },
        AgentCommand(
            "startup.remove", .danger, "Stop a startup item and move its file to the Trash.", [item],
            covers: ["StartupModel.askToRemove", "StartupModel.remove"], shows: { _ in AgentPlaceHint(.section(.startup)) }
        ) { call in
            let found = try startupItem(call)
            guard found.canRemove else { throw AgentRefusal(.unavailable, "\(found.name) cannot be removed. It can be turned off with startup.set_enabled if can_change is true.") }
            return try said(await call.app.startup.remove(found, opensSettings: false))
        },
        ]
    }

    private static func startupItem(_ call: AgentCall) throws(AgentRefusal) -> StartupItem {
        try requireScan(call.app.startup)
        let id = try call.required("item")
        guard let found = call.app.startup.report?.item(id) else { throw .notFound("There is no startup item \"\(id)\". startup.list has the ids.") }
        return found
    }

    private static func said(_ outcome: StartupManager.Outcome?) throws(AgentRefusal) -> JSON {
        switch outcome {
        case .changed(let isOn, let note): return .fields(["changed": true, "on": .bool(isOn), "note": .text(note)])
        case .removed: return ["removed": true, "undo": "Its file is in the Trash. trash.put_back brings it back."]
        case .needsSystemSettings(let what): throw .init(.unavailable, "Only the person can change this, in System Settings, Login Items. \(what)")
        case .refused(let why): throw .init(.unavailable, why)
        case .failed(let why): throw .init(.failed, why)
        case nil: throw .init(.busy, "Another startup item is being changed. Try again.")
        }
    }

    // MARK: - Maintenance

    static var maintenance: [AgentCommand] {
        [
        AgentCommand(
            "maintenance.list", .read, "The maintenance tasks, what each does, the command behind it and how its last run went.",
            covers: ["MaintenanceModel.canRun"], shows: { _ in AgentPlaceHint(.section(.maintenance)) }
        ) { call in
            let model = call.app.maintenance
            if model.phase == .idle { await model.scan() }
            return [
                "tasks": .array(model.tasks.map { task in
                    .fields([
                        "task": .string(task.id.rawValue), "title": .string(task.title), "what": .string(task.text), "note": .text(task.meta),
                        "command": .text(task.command), "can_run": .bool(model.canRun(task)), "last_run": .date(task.lastRun?.date),
                        "last_result": .text(task.lastRun?.result), "problem": .text(model.problems[task.id]),
                    ])
                }),
                "helper": .string(model.helper.rawValue),
            ]
        },
        AgentCommand(
            "maintenance.run", .danger, "Run one maintenance task. Most need the helper tool. Reindexing makes Spotlight incomplete for a while.",
            [AgentParam("task", .choice(MaintenanceTaskID.allCases.map(\.rawValue)), "Which one.", required: true)],
            covers: ["MaintenanceModel.run"], shows: { call in AgentPlaceHint(.section(.maintenance), target: call.text("task").map { "row:\($0)" }) }
        ) { call in
            let model = call.app.maintenance
            if model.phase == .idle { await model.scan() }
            guard let id = MaintenanceTaskID(rawValue: try call.required("task")), let task = model.tasks.first(where: { $0.id == id })
            else { throw AgentRefusal.notFound("There is no such task.") }
            guard model.canRun(task) else {
                throw AgentRefusal(.unavailable, "\(task.title) needs the helper tool, which is not installed (\(model.helper.rawValue)). helper.install sets it up; macOS then asks the person to allow it.")
            }
            return try await call.job(task.title, shown: task.title) {
                guard let outcome = await model.run(id) else { throw AgentRefusal(.busy, "\(task.title) is already running.") }
                guard outcome.ok else { throw AgentRefusal(.failed, outcome.result) }
                return .fields(["result": .string(outcome.result), "bytes": outcome.bytes > 0 ? .int(outcome.bytes) : nil])
            }
        },
        ]
    }

    // MARK: - The disk

    static var disk: [AgentCommand] {
        [
        AgentCommand(
            "disk.volumes", .read, "The disks that are connected.", covers: ["DiskMapModel.refreshVolumes"]
        ) { call in
            await call.app.diskMap.refreshVolumes()
            return ["volumes": .array(call.app.diskMap.volumes.map { ["name": .string($0.name), "path": .string($0.root), "startup": .bool($0.isStartup)] })]
        },
        AgentCommand(
            "disk.map", .read,
            "What uses the space in a folder, largest first, a few levels deep, with whether it is safe to clear, worth a look, or to keep.",
            [
                AgentParam("path", .text, "The folder, inside the home folder or on a connected disk. Leave it out for the home folder."),
                AgentParam("depth", .integer, "How many levels down (1 to 4, default 2)."),
                AgentParam("min_bytes", .integer, "Leave out what is smaller (default 100 MB)."),
            ],
            covers: ["DiskMapModel.select", "DiskMapModel.click", "DiskMapModel.zoom", "DiskMapModel.go", "DiskMapModel.choose",
                     "DiskMapModel.summary", "DiskMapModel.focusNote"],
            shows: { call in AgentPlaceHint(.section(.diskMap), call.text("path").map { ["path": $0] } ?? [:]) }
        ) { call in
            let app = call.app, env = app.context.env
            let folder = env.expand(call.text("path") ?? env.home.path).standardizedFileURL
            await app.diskMap.refreshVolumes()
            // Links are followed before looking where it is, so a link leads nowhere new.
            let real = SettingsPaths.real(folder, env: env).path
            let roots = [SettingsPaths.real(env.home, env: env).path] + app.diskMap.volumes.filter { !$0.isStartup }.map(\.root)
            guard roots.contains(where: { real == $0 || real.hasPrefix($0 + "/") }) else {
                throw AgentRefusal(.unavailable, "Sauber looks inside the home folder and on connected disks only.")
            }
            guard app.context.isDemo || FSScan.exists(folder) else { throw AgentRefusal.notFound("There is nothing at \(folder.path).") }
            let depth = min(max(call.number("depth") ?? 2, 1), 4), least = Int64(call.number("min_bytes") ?? 100_000_000)
            let scanner = DiskMapScanner(context: app.context)
            // Only reads, and touches nothing the window shows, so it need not wait its turn.
            return try await call.job("Measuring \(env.display(folder))", shown: L("Measuring \(env.display(folder))"), exclusive: false) {
                let tree = await scanner.tree(of: folder, levels: depth)
                try Task.checkCancellation()
                guard !tree.unreadable else { throw AgentRefusal(.failed, "macOS does not let Sauber read \(env.display(folder)).") }
                var left = 150
                return nodeJSON(tree, depth: depth, least: least, units: app.units, left: &left)
            }
        },
        ]
    }

    private static func nodeJSON(_ node: DiskMapNode, depth: Int, least: Int64, units: ByteUnits, left: inout Int) -> JSON {
        left -= 1
        var children: [JSON] = []
        var hidden: Int64 = 0, hiddenCount = 0
        if depth > 0 {
            for child in node.sortedChildren {
                if child.bytes >= least, child.kind != .smaller, left > 0 {
                    children.append(nodeJSON(child, depth: depth - 1, least: least, units: units, left: &left))
                } else {
                    hidden += child.bytes
                    hiddenCount += max(child.itemCount, 1)
                }
            }
        }
        return .fields([
            "name": .string(node.title), "path": .text(node.path), "bytes": .int(node.bytes), "size": .string(ByteFormat.string(node.bytes, units: units)),
            "state": node.kind == .folder && node.isMixed ? nil : .string(node.dominantState.rawValue),
            "safe_bytes": node.safeBytes > 0 ? .int(node.safeBytes) : nil, "section": .text(node.section?.rawValue), "reason": .text(node.reason),
            "contains": children.isEmpty ? nil : .array(children),
            "smaller": hiddenCount > 0 ? .string("\(hiddenCount) more, \(ByteFormat.string(hidden, units: units)) together") : nil,
        ])
    }

    // MARK: - Protection

    static var protection: [AgentCommand] {
        [
        AgentCommand(
            "protection.findings", .read,
            "The security check: macOS protections that are on or off, apps whose signature fails, what the deep scan flagged, and browsing traces.",
            shows: { _ in AgentPlaceHint(.section(.protection)) }
        ) { call in
            let model = call.app.protection
            try requireScan(model)
            guard let report = model.report else { throw AgentRefusal(.unavailable, "Run scan.start with section \"protection\" first.") }
            return .fields([
                "summary": .string(report.summary()), "checked": .date(report.checkedAt),
                "protections": .array(report.protections.map { .fields(["name": .string($0.kind.rawValue), "state": .string($0.state.rawValue), "note": .text($0.note)]) }),
                "apps_checked": .count(report.signatures.checked),
                "failing_apps": .array(report.signatures.failing.prefix(50).map {
                    .fields(["name": .string($0.name), "path": .string($0.path), "signature": .string($0.kind.rawValue), "problem": .text($0.problem)])
                }),
                "deep_scan": .fields([
                    "installed": .bool(report.deepScan.installed), "running": .bool(model.isDeepScanning), "summary": .string(report.deepScan.summary),
                    "flagged": .array((report.deepScan.last?.findings ?? []).prefix(50).map { ["path": .string($0.path), "signature": .string($0.signature)] }),
                    "install_with": report.deepScan.installed ? nil : .string(DeepScanStatus.installCommand),
                ]),
                "traces": .array(report.traces.map { trace in
                    .fields([
                        "trace": .string(trace.id), "name": .string(trace.name), "holds": .string(trace.holds), "bytes": trace.bytes.map { .int($0) },
                        "can_clear": .bool(trace.clearable), "cannot_be_removed": .text(trace.blocked),
                    ])
                }),
            ])
        },
        AgentCommand(
            "protection.deep_scan", .read, "Read every file in the chosen folders with ClamAV. Can take an hour. Answers with a job.",
            covers: ["ProtectionModel.startDeepScan"], shows: { _ in AgentPlaceHint(.section(.protection)) }
        ) { call in
            let model = call.app.protection
            try requireScan(model)
            guard model.report?.deepScan.installed == true || call.app.context.isDemo else {
                throw AgentRefusal(.unavailable, "ClamAV is not installed. The person can install it with: \(DeepScanStatus.installCommand)")
            }
            guard model.deepActivity == .idle else { throw AgentRefusal(.busy, "A deep scan or a signature update is running.") }
            guard !call.app.settings.value.deepScanFolders.isEmpty else { throw AgentRefusal(.unavailable, "No folders are chosen for the deep scan. settings.set can name them in deepScanFolders.") }
            return try await call.job("Deep scan", shown: L("Deep scan"), exclusive: false, stop: { model.stopDeepScan() }) {
                model.startDeepScan()
                while model.isDeepScanning { try? await Task.sleep(for: .milliseconds(200)) }
                let last = model.report?.deepScan.last
                if let failure = last?.failure { throw AgentRefusal(.failed, failure) }
                return .fields([
                    "files_read": last.map { .count($0.filesScanned) }, "summary": .text(model.notice),
                    "flagged": .array((last?.findings ?? []).prefix(50).map { ["path": .string($0.path), "signature": .string($0.signature)] }),
                ])
            }
        },
        AgentCommand(
            "protection.deep_scan_stop", .read, "Stop the deep scan.", covers: ["ProtectionModel.stopDeepScan"]
        ) { call in
            let was = call.app.protection.isDeepScanning
            call.app.protection.stopDeepScan()
            return ["stopped": .bool(was)]
        },
        AgentCommand(
            "protection.update_signatures", .danger, "Download ClamAV's newest signatures from the internet.",
            covers: ["ProtectionModel.updateSignatures"], shows: { _ in AgentPlaceHint(.section(.protection)) }
        ) { call in
            let model = call.app.protection
            try requireScan(model)
            guard model.report?.deepScan.installed == true else { throw AgentRefusal(.unavailable, "ClamAV is not installed.") }
            guard model.deepActivity == .idle else { throw AgentRefusal(.busy, "A deep scan or a signature update is running.") }
            return try await call.job("Updating signatures", shown: L("Updating signatures"), exclusive: false) {
                await model.updateSignatures()
                return .fields(["result": .text(model.notice), "updated": .date(model.report?.deepScan.signaturesUpdated)])
            }
        },
        AgentCommand(
            "protection.preview_traces", .read,
            "Says exactly what clearing browsing and app traces would remove. Removes nothing. The answer has a plan for protection.clear_traces.",
            [AgentParam("traces", .texts, "Trace ids from protection.findings.", required: true)], shows: { _ in AgentPlaceHint(.section(.protection)) }
        ) { call in
            let model = call.app.protection
            try requireScan(model)
            let ids = Set(call.texts("traces"))
            let found = model.clearableTraces.filter { ids.contains($0.id) }
            guard !ids.isEmpty, found.count == ids.count else { throw AgentRefusal.notFound("One of these is not a trace that can be cleared. protection.findings lists them.") }
            let plan = try call.service.plans.make(.traces(ids))
            return [
                "plan": .string(plan.id),
                "traces": .array(found.map { trace in
                    .fields([
                        "name": .string(trace.name), "holds": .string(trace.holds), "what_happens": .text(trace.whatHappens),
                        "paths": .strings((trace.files + trace.folders).prefix(10).map(\.path)),
                        "close_first": trace.requiresClosedApps.isEmpty ? nil : .strings(trace.requiresClosedApps),
                    ])
                }),
                "next": next(plan),
            ]
        },
        AgentCommand(
            "protection.clear_traces", .danger, "Carry out a traces preview: clears history, cookies or recent-item lists for good.", [plan],
            covers: ["ProtectionModel.clearSelectedTraces", "ProtectionModel.clear"], shows: { _ in AgentPlaceHint(.section(.protection)) }
        ) { call in
            try call.requireIdle()
            guard case .traces(let ids) = try call.service.plans.take(call.required("plan"), for: "protection.clear_traces").work else { throw AgentRefusal(.stalePlan, "Make a new preview.") }
            return try await call.job("Clearing traces", shown: L("Clearing traces")) { await call.app.protection.clear(traces: ids).json(call.app.units) }
        },
        ]
    }
}
