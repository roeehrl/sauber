import Foundation
import SauberCore

extension AgentCommands {
    // MARK: - Settings, the schedule and exclusions

    static var settings: [AgentCommand] {
        [
        AgentCommand(
            "settings.get", .read, "Sauber's settings with the values each can have. The schedule and the exclusions have commands of their own.",
            shows: { _ in AgentPlaceHint(.settings(.general)) }
        ) { call in
            ["settings": .object(Dictionary(uniqueKeysWithValues: AgentSetting.all.map { setting in
                (setting.name, JSON.object(["value": setting.read(call.app), "allowed": .string(setting.allowed), "what": .string(setting.what)]))
            }))]
        },
        AgentCommand(
            "settings.set", .danger, "Change settings. All of them are checked first; if one is wrong, none is changed.",
            [AgentParam("changes", .object, "Names from settings.get with their new values.", required: true)],
            covers: ["SettingsActions.setOpensAtLogin", "SettingsActions.setDeveloperScope", "SettingsActions.addProjectFolders",
                     "SettingsActions.removeProjectFolder", "SettingsActions.setDeepScanFolders", "DeveloperModel.applyScope", "DuplicatesModel.setKeepRule", "UpdateModel.setDailyCheck",
                     "UpdateModel.answer", "ProtectionModel.virusTotalSettingChanged"],
            shows: { call in
                let first = call.args["changes"]?.object?.keys.sorted().first
                let setting = AgentSetting.all.first { $0.name == first }
                return AgentPlaceHint(setting?.screen ?? .settings(.general), target: setting?.row.map { "setting:\($0)" })
            }
        ) { call in
            let changes = call.args["changes"]?.object ?? [:]
            guard !changes.isEmpty else { throw AgentRefusal.badRequest("Name at least one setting.") }
            var work: [(name: String, apply: @MainActor (AppModel) async throws -> Void)] = []
            for (name, value) in changes.sorted(by: { $0.key < $1.key }) {
                guard let setting = AgentSetting.all.first(where: { $0.name == name }) else {
                    throw AgentRefusal.notFound("There is no setting \"\(name)\" that an agent can change. settings.get lists them.")
                }
                guard let apply = setting.change(value) else { throw AgentRefusal.badRequest("\(name) must be \(setting.allowed). Nothing was changed.") }
                work.append((name, apply))
            }
            var out: [String: JSON] = [:]
            for item in work {
                try await item.apply(call.app)
                out[item.name] = AgentSetting.all.first { $0.name == item.name }?.read(call.app)
            }
            return ["settings": .object(out)]
        },
        AgentCommand(
            "schedule.get", .read, "The weekly scan: whether it is on, when, what it does afterwards, and the low space warning.",
            shows: { _ in AgentPlaceHint(.settings(.schedule)) }
        ) { call in
            await call.app.settingsActions.checkSchedule()
            return schedule(call.app)
        },
        AgentCommand(
            "schedule.set", .danger, "Change the weekly scan or the low space warning. What you leave out stays as it is.",
            [
                AgentParam("weekly_scan", .flag, "Scan once a week."),
                AgentParam("weekday", .choice(SettingsChoices.weekdays), "On which day."),
                AgentParam("hour", .integer, "At which hour, 0 to 23."),
                AgentParam("afterwards", .choice(SauberSettings.AfterScheduledScan.allCases.map(\.rawValue)), "reportOnly posts a notification; cleanSafe also clears what is safe, with nobody watching."),
                AgentParam("warn_when_low", .flag, "Post a notification when space runs low."),
                AgentParam("low_bytes", .integer, "Below how many free bytes that is (at least 1 GB)."),
            ],
            covers: ["SettingsActions.changeSchedule", "SettingsActions.scheduleAgain", "MaintenanceModel.applySchedule", "MaintenanceModel.reconcileSchedule"],
            shows: { _ in AgentPlaceHint(.settings(.schedule)) }
        ) { call in
            let weekday = call.text("weekday").flatMap { SettingsChoices.weekdays.firstIndex(of: $0) }.map { $0 + 1 }
            if let hour = call.number("hour"), !(0...23).contains(hour) { throw AgentRefusal.badRequest("hour must be from 0 to 23.") }
            if let low = call.number("low_bytes"), low < 1_000_000_000 { throw AgentRefusal.badRequest("low_bytes must be at least 1000000000.") }
            let failure = await call.app.settingsActions.changeSchedule { s in
                s.weeklyScan = call.args["weekly_scan"]?.bool ?? s.weeklyScan
                s.scheduleWeekday = weekday ?? s.scheduleWeekday
                s.scheduleHour = call.number("hour") ?? s.scheduleHour
                s.afterScheduledScan = call.text("afterwards").flatMap(SauberSettings.AfterScheduledScan.init) ?? s.afterScheduledScan
                s.warnWhenSpaceIsLow = call.args["warn_when_low"]?.bool ?? s.warnWhenSpaceIsLow
                s.lowSpaceBytes = call.number("low_bytes").map(Int64.init) ?? s.lowSpaceBytes
            }
            if let failure { throw AgentRefusal(.failed, failure) }
            return schedule(call.app)
        },
        AgentCommand(
            "exclusions.list", .read, "The files and folders every scan leaves alone.", shows: { _ in AgentPlaceHint(.settings(.exclusions)) }
        ) { call in
            .fields([
                "exclusions": .strings(call.app.settings.value.exclusions),
                "warning": call.app.settingsActions.exclusionsAreLost
                    ? "The stored list could not be read, so it may be incomplete. exclusions.confirm_list says that it is right as it is." : nil,
            ])
        },
        AgentCommand(
            "exclusions.add", .write, "Have every scan leave files or folders alone.",
            [AgentParam("paths", .texts, "Full paths, or paths that start with ~.", required: true)],
            covers: ["SettingsActions.exclude", "SystemJunkModel.exclude"], shows: { _ in AgentPlaceHint(.settings(.exclusions)) }
        ) { call in
            let paths = call.texts("paths")
            guard !paths.isEmpty else { throw AgentRefusal.badRequest("Name at least one path.") }
            let env = call.app.context.env
            let notes = call.app.settingsActions.exclude(paths.map(env.expand))
            let list = call.app.settings.value.exclusions
            // Says so when a path is not protected after all, so nobody counts on it.
            let open = paths.filter { path in
                let place = SettingsPaths.real(env.expand(path), env: env)
                return !list.contains { SettingsPaths.covers(env.expand($0), env.expand(path)) || SettingsPaths.covers(env.expand($0), place) }
            }
            guard open.count < paths.count else {
                throw AgentRefusal(.failed, "Nothing was excluded. " + notes.joined(separator: " "))
            }
            return .fields([
                "exclusions": .strings(list), "not_excluded": open.isEmpty ? nil : .strings(open), "notes": notes.isEmpty ? nil : .strings(notes),
                "next": "A finding that is listed already stays until the next scan.",
            ])
        },
        AgentCommand(
            "exclusions.remove", .danger, "Take paths off the list, so scans look at them again and may offer them for cleaning.",
            [AgentParam("paths", .texts, "Paths as exclusions.list gives them.", required: true)],
            covers: ["SettingsActions.removeExclusion"], shows: { _ in AgentPlaceHint(.settings(.exclusions)) }
        ) { call in
            let known = call.app.settings.value.exclusions, env = call.app.context.env
            // "~/a" and the full path of it are the same place.
            let entries = try call.texts("paths").map { path in
                guard let entry = known.first(where: { $0 == path || env.expand($0).path == env.expand(path).path }) else {
                    throw AgentRefusal.notFound("\"\(path)\" is not on the list.")
                }
                return entry
            }
            for entry in entries { call.app.settingsActions.removeExclusion(entry) }
            return ["exclusions": .strings(call.app.settings.value.exclusions)]
        },
        AgentCommand(
            "exclusions.confirm_list", .danger, "Say that the list of exclusions is right although the stored one was damaged. Only after the person looked at it.",
            covers: ["SettingsActions.confirmExclusions"], shows: { _ in AgentPlaceHint(.settings(.exclusions)) }
        ) { call in
            call.app.settingsActions.confirmExclusions()
            return ["exclusions": .strings(call.app.settings.value.exclusions)]
        },
        ]
    }

    private static func schedule(_ app: AppModel) -> JSON {
        let s = app.settings.value
        return .fields([
            "weekly_scan": .bool(s.weeklyScan), "weekday": .string(SettingsChoices.weekday(s.scheduleWeekday)), "hour": .count(s.scheduleHour),
            "afterwards": .string(s.afterScheduledScan.rawValue), "warn_when_low": .bool(s.warnWhenSpaceIsLow), "low_bytes": .int(s.lowSpaceBytes),
            "problem": .text(app.settingsActions.scheduleProblem), "missing": app.settingsActions.scheduleIsMissing ? "macOS does not have the weekly scan scheduled. schedule.set puts that right." : nil,
        ])
    }

    // MARK: - Updates, the helper tool and the log

    static var other: [AgentCommand] {
        [
        AgentCommand("updates.status", .read, "This version of Sauber, the newest one known, and whether it can be installed.", shows: { _ in AgentPlaceHint(.settings(.updates)) }) { call in
            updates(call.app.updates)
        },
        AgentCommand(
            "updates.check", .read, "Ask GitHub now whether there is a newer version of Sauber.", covers: ["UpdateModel.checkNow"],
            shows: { _ in AgentPlaceHint(.settings(.updates)) }
        ) { call in
            await call.app.updates.checkNow()
            if let problem = call.app.updates.problem {
                throw AgentRefusal(.failed, call.app.updates.needsToken ? "\(problem) The person can store a GitHub token in Settings, Updates. Do not ask them for it here." : problem)
            }
            return updates(call.app.updates)
        },
        AgentCommand(
            "updates.install", .danger,
            "Install the newer version of Sauber. Sauber closes and opens again; the connection comes back with the next call. It waits for a scan or a clean to end.",
            covers: ["UpdateModel.install", "UpdateModel.installNow", "UpdateModel.reopenNow", "UpdateModel.cancelWaiting"],
            shows: { _ in AgentPlaceHint(.settings(.updates)) }
        ) { call in
            let model = call.app.updates
            guard model.isNewer else { throw AgentRefusal(.unavailable, "There is no newer version. updates.check asks again.") }
            if let blocker = model.blocker { throw AgentRefusal(.unavailable, blocker.description) }
            guard model.activity == .idle else { throw AgentRefusal(.busy, "An update is already on its way.") }
            model.install()
            return updates(model)
        },
        AgentCommand("helper.status", .read, "The helper tool that does what needs an administrator: whether it is installed.", shows: { _ in AgentPlaceHint(.section(.maintenance)) }) { call in
            await call.app.access.refreshHelper()
            return helper(call.app)
        },
        AgentCommand(
            "helper.install", .danger, "Set up the helper tool. macOS then asks the person to allow it in System Settings.",
            covers: ["AccessModel.installHelper", "MaintenanceModel.installHelper"], shows: { _ in AgentPlaceHint(.section(.maintenance)) }
        ) { call in
            await call.app.maintenance.installHelper()
            await call.app.access.refreshHelper()
            if let problem = call.app.maintenance.helperProblem { throw AgentRefusal(.failed, problem) }
            return helper(call.app)
        },
        AgentCommand(
            "helper.remove", .danger, "Take the helper tool out. Maintenance tasks that need it stop working.",
            covers: ["AccessModel.removeHelper", "MaintenanceModel.removeHelper"], shows: { _ in AgentPlaceHint(.section(.maintenance)) }
        ) { call in
            await call.app.maintenance.removeHelper()
            await call.app.access.refreshHelper()
            if let problem = call.app.maintenance.helperProblem { throw AgentRefusal(.failed, problem) }
            return helper(call.app)
        },
        AgentCommand(
            "log.entries", .read, "What Sauber did lately: scans, cleans, uninstalls, maintenance, and which agent asked for it.",
            [AgentParam("with_paths", .flag, "Also the paths each removal was about."), .limit, .offset],
            shows: { _ in AgentPlaceHint(.section(.maintenance)) }
        ) { call in
            let entries = await call.app.context.log.entries(limit: 500)
            return .object(call.page(entries) { entry in
                .fields([
                    "at": .date(entry.date), "kind": .string(entry.kind.rawValue), "title": .string(entry.title), "result": .string(entry.result),
                    "by": .string(entry.by ?? "the person"), "bytes": entry.bytes.map { .int($0) },
                    "paths": call.flag("with_paths") && !entry.details.isEmpty ? .strings(entry.details.prefix(30).map(\.path)) : nil,
                ])
            })
        },
        ]
    }

    private static func updates(_ model: UpdateModel) -> JSON {
        let activity = switch model.activity {
        case .idle: "idle"
        case .checking: "checking"
        case .waiting: "waiting for a scan or a clean to end"
        case .installing: "installing"
        case .installed: "installed, about to reopen"
        }
        return .fields([
            "version": .string(model.currentVersion), "newest": .text(model.release?.version), "newer": .bool(model.isNewer),
            "notes": model.isNewer ? .text(model.release.map { String($0.notes.prefix(4000)) }) : nil, "last_checked": .date(model.lastChecked),
            "cannot_install": .text(model.blocker?.description), "state": .string(activity), "problem": .text(model.problem),
            "token_stored": model.needsToken ? false : nil,
        ])
    }

    private static func helper(_ app: AppModel) -> JSON {
        let status = app.access.helper ?? app.maintenance.helper
        return .fields([
            "status": .string(status.rawValue),
            "next": status == .needsApproval ? "Only the person can allow it: System Settings, General, Login Items & Extensions." : nil,
        ])
    }
}

/// A setting agents can read and change, with the check of a new value.
struct AgentSetting {
    let name: String
    let what: String
    /// What a value may be, as the end of "must be …".
    let allowed: String
    let screen: AgentScreen
    /// The title of its row in Settings, in the words the window has: that is how the row is
    /// found there.
    let row: String?
    let read: @MainActor (AppModel) -> JSON
    /// Nil when the value does not fit.
    let change: (JSON) -> Change?

    typealias Change = @MainActor (AppModel) async throws -> Void
    private static func apply(_ change: @escaping Change) -> Change { change }

    private static func plain<Value: Sendable>(
        _ name: String, _ what: String, _ allowed: String, _ tab: SettingsTab, _ row: String?,
        _ path: WritableKeyPath<SauberSettings, Value> & Sendable, json: @escaping (Value) -> JSON, value: @escaping (JSON) -> Value?
    ) -> AgentSetting {
        AgentSetting(
            name: name, what: what, allowed: allowed, screen: .settings(tab), row: row, read: { json($0.settings.value[keyPath: path]) },
            change: { new in value(new).map { value in apply { $0.settings.value[keyPath: path] = value } } })
    }

    private static func flag(_ name: String, _ what: String, _ tab: SettingsTab, _ row: String?, _ path: WritableKeyPath<SauberSettings, Bool> & Sendable) -> AgentSetting {
        plain(name, what, "true or false", tab, row, path, json: { .bool($0) }, value: \.bool)
    }

    private static func number(
        _ name: String, _ what: String, _ range: ClosedRange<Int64>, _ tab: SettingsTab, _ row: String?, _ path: WritableKeyPath<SauberSettings, Int> & Sendable
    ) -> AgentSetting {
        plain(name, what, "a whole number from \(range.lowerBound) to \(range.upperBound)", tab, row, path, json: { .count($0) },
              value: { $0.int.flatMap { range.contains($0) ? Int($0) : nil } })
    }

    private static func bytes(_ name: String, _ what: String, atLeast least: Int64, _ tab: SettingsTab, _ row: String?, _ path: WritableKeyPath<SauberSettings, Int64> & Sendable) -> AgentSetting {
        plain(name, what, "a number of bytes from \(least) up", tab, row, path, json: { .int($0) }, value: { $0.int.flatMap { $0 >= least && $0 < 1 << 50 ? $0 : nil } })
    }

    private static func word<Value: RawRepresentable & CaseIterable & Sendable>(
        _ name: String, _ what: String, _ tab: SettingsTab, _ row: String?, _ path: WritableKeyPath<SauberSettings, Value> & Sendable,
        then: @escaping @MainActor (AppModel, Value) -> Void = { _, _ in }
    ) -> AgentSetting where Value.RawValue == String {
        AgentSetting(
            name: name, what: what, allowed: "one of: " + Value.allCases.map(\.rawValue).joined(separator: ", "), screen: .settings(tab), row: row,
            read: { .string($0.settings.value[keyPath: path].rawValue) },
            change: { new in
                new.string.flatMap(Value.init(rawValue:)).map { value in
                    apply { app in
                        app.settings.value[keyPath: path] = value
                        then(app, value)
                    }
                }
            })
    }

    private static func paths(_ value: JSON) -> [String]? {
        guard let list = value.array else { return nil }
        let paths = list.compactMap(\.string)
        return paths.count == list.count && paths.allSatisfy { $0.hasPrefix("/") || $0.hasPrefix("~") } ? paths : nil
    }

    static let all: [AgentSetting] = [
        word("appearance", "How Sauber looks.", .general, L("Appearance"), \.appearance),
        word("units", "Sizes in thousands (decimal, as Finder) or in 1024s (binary).", .general, L("Show sizes as"), \.units),
        AgentSetting(
            name: "openAtLogin", what: "Open Sauber when the person logs in.", allowed: "true or false", screen: .settings(.general), row: L("Open Sauber at login"),
            read: { .bool($0.settingsActions.opensAtLogin) },
            change: { new in new.bool.map { on in apply { app in if let why = await app.settingsActions.setOpensAtLogin(on) { throw AgentRefusal(.failed, why) } } } }),
        word("cacheRemoval", "What happens to caches and build folders: delete, or move to the Trash. The person's own files always go to the Trash.", .general, L("Caches and build folders"), \.cacheRemoval),
        number("logRetentionDays", "How long the activity log is kept.", 1...3650, .general, L("Keep the cleaning log for"), \.logRetentionDays),
        bytes("largeFileMinimumBytes", "From which size a file counts as large.", atLeast: 1_000_000, .scanning, L("List files over"), \.largeFileMinimumBytes),
        number("oldFileMinimumDays", "After how many days without being opened a file counts as old.", 1...36500, .scanning, L("Unopened for at least"), \.oldFileMinimumDays),
        word("keepDuplicate", "Which copy of a duplicate stays.", .scanning, L("Copy to keep"), \.keepDuplicate, then: { $0.duplicates.setKeepRule($1) }),
        bytes("duplicateMinimumBytes", "From which size duplicates are looked for.", atLeast: 1, .scanning, L("Smallest duplicate worth listing"), \.duplicateMinimumBytes),
        AgentSetting(
            name: "developerScope", what: "What Developer selects by itself: only what has not been used for a while, or everything that is rebuilt.",
            allowed: "one of: " + SauberSettings.DeveloperScope.allCases.map(\.rawValue).joined(separator: ", "), screen: .settings(.developer), row: L("What to select"),
            read: { .string($0.settings.value.developerScope.rawValue) },
            change: { new in new.string.flatMap(SauberSettings.DeveloperScope.init).map { scope in apply { $0.settingsActions.setDeveloperScope(scope) } } }),
        number("staleBuildFolderDays", "After how many days a build folder counts as old.", 1...3650, .developer, L("A build folder is stale when untouched for"), \.staleBuildFolderDays),
        number("staleSimulatorDays", "After how many days a simulator counts as old.", 1...3650, .developer, L("A simulator is stale when not booted for"), \.staleSimulatorDays),
        AgentSetting(
            name: "projectFolders", what: "The folders searched for projects. An empty list means the whole home folder.", allowed: "a list of full paths",
            screen: .settings(.developer), row: nil, read: { .strings($0.settings.value.projectFolders) },
            change: { new in
                paths(new).map { folders in
                    apply { app in
                        let env = app.context.env
                        for old in app.settings.value.projectFolders { app.settingsActions.removeProjectFolder(old) }
                        let notes = app.settingsActions.addProjectFolders(folders.map(env.expand))
                        if let note = notes.first { throw AgentRefusal(.failed, "The list was changed, with this left out or stored differently: \(note)") }
                    }
                }
            }),
        flag("showMenuBarItem", "Show Sauber in the menu bar.", .menuBar, L("Show Sauber in the menu bar"), \.showMenuBarItem),
        flag("menuBarShowsFreeSpace", "Show the free space beside the menu bar icon.", .menuBar, L("Show free space beside the icon"), \.menuBarShowsFreeSpace),
        flag("menuBarLiveFigures", "Show live figures in the menu bar popover.", .menuBar, L("Live figures"), \.menuBarLiveFigures),
        AgentSetting(
            name: "updateCheck", what: "Ask GitHub once a day for a newer version of Sauber.", allowed: "\"on\" or \"off\"", screen: .settings(.updates),
            row: nil, read: { .string($0.updates.dailyCheck.rawValue) },
            change: { new in ["on", "off"].contains(new.string ?? "") ? apply { $0.updates.setDailyCheck(new.string == "on") } : nil }),
        AgentSetting(
            name: "deepScanFolders", what: "The folders the deep scan reads.", allowed: "a list of full paths", screen: .section(.protection), row: nil,
            read: { .strings($0.settings.value.deepScanFolders) },
            change: { new in paths(new).map { folders in apply { app in app.settingsActions.setDeepScanFolders(folders.map(app.context.env.expand)) } } }),
        AgentSetting(
            name: "virusTotalLookups", what: "Look up flagged files at VirusTotal by their fingerprint. Needs a key the person stores.", allowed: "true or false",
            screen: .section(.protection), row: nil, read: { .bool($0.settings.value.virusTotalLookups) },
            change: { new in
                new.bool.map { on in
                    apply { app in
                        app.settings.value.virusTotalLookups = on
                        app.protection.virusTotalSettingChanged()
                    }
                }
            }),
        word("agentShowing", "How much of its work an agent shows in the window.", .agents, L("Show the work"), \.agentShowing),
    ]
}
