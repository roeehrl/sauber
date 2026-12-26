## from core-files-junk (branch worktree-agent-a6ef8619167fca822, a7e1199)
1. UI SystemJunkScreen.swift:287 -> use kind.id.counted(kind.entries) instead of count + noun
2. UI LargeFilesModel.swift:182-190, 211-212 -> L("Over \(…)"), L("Unopened for \(…)")
3. UI DuplicatesScreen.swift:119, :270 -> sentence with sizeFloor; partOf as %@ in one key
4. Core DeveloperCleaner.swift:141 "it has a source code repository in it" unwrapped
- unit words (GB) in ByteFormat/Support; FilePhrases.sizeFloor, SystemJunkFormat.size left
## from core-rest (branch worktree-agent-a5ea8e6f8deeeb305, 5146d2d)
- "\(name) is open" in Sections/Developer/DeveloperTools.swift:253, PackageCaches.swift:147, Sections/SystemJunk/SystemJunkScanner.swift:291 -> L("\(name) is open")
- logTitle: literals passed to engine.run: UI SystemJunkModel, StatsModel "Empty Trash", LargeFilesModel, DuplicatesModel; Sections DeveloperCleaner, PrivacyTraces, StartupManager, ApplicationsCleaner
- UI Agents/AgentService.swift:98 "Agents cannot connect. \(error)"
- UI StartupScreen.swift:109,151 hasPrefix("Login items") must match wrapped note
- ByteFormat still en_US number marks; unit words unwrapped
- English change: "1 item" singular in activity log / folded row
## from core-developer (worktree-agent-a0c93786020492f82, 14e00f4)
- MaintenanceText.ago in Sections/Maintenance/MaintenanceReport.swift builds "3 months ago" in English (and StartupText.ago) -> localize (owner: core-protection-diskmap chunk has Maintenance)
- UI Screens/Developer/DeveloperScreen.swift cleanResult: "... was left alone: \(why)." sentences with English pluralising
- %lld projects/%lld folders plural agree
## from ui-rest (worktree-agent-a688355f83880b620, 9b18d70)
- Settings panes row titles must be exact keys: "Appearance","Show sizes as","Open Sauber at login","Caches and build folders","Keep the cleaning log for","List files over","Unopened for at least","Copy to keep","Smallest duplicate worth listing","What to select","A build folder is stale when untouched for","A simulator is stale when not booted for","Show Sauber in the menu bar","Show free space beside the icon","Live figures","Show the work"
- Duplicates folded row: L("\(n) more")
- SettingsAgentsPane.swift:61 "Has not done anything yet"
- Screens callers of Fmt.count(n,"noun") -> L + plural
- Core ActivityEntry titles/skip reasons wrap same way
- shared scratchpad rep.py collision 01:31-01:35: check other agents' trees
## from core-apps-startup (worktree-agent-a463777931f84cec4, 146c33d)
- UI StartupScreen.swift:25 SummaryLine(report.figure, report.summary): verb chosen by count==1 -> one counted key
- engine skipped/failures fragments after colon
- "Excluded in Settings" also in Sections/SystemJunk/SystemJunkScanner.swift 640,715 same key
- StartupText.format dates en_GB month names (use LocalDate from core-rest?)
- sentences joined with a space (ja/zh)
## from ui-screens-a (worktree-agent-accf8279fc0cec450, 8482561)
- UI Model/SectionModel.swift SettingsTab.title unwrapped; SectionID titles; SectionPhase texts
- Components/Layout.swift Fmt.count/ago/day
- Core Protection: ProtectionFormat.list/plural, summaries (core-protection-diskmap chunk pending)
- Key collisions: "Clear" (verdict pill vs destructive button), "Open" (running pill vs action) -> need distinct keys / comment
- dates en_GB "MMM yyyy" AppsFormat.monthAndYear
## STATE (for me)
- merged into languages so far: core-files-junk, core-rest, core-developer. To merge: ui-rest a688355f83880b620, core-apps-startup a463777931f84cec4, ui-screens-a accf8279fc0cec450. Pending agents: core-protection-diskmap a5cc1436d1c77a2e5, ui-screens-b ae3c878e261c61641
- branches named worktree-agent-<id>; remove Localization/BRIEF.md before PR; worktrees under .claude/worktrees (remove with git worktree remove after merge)
## VM feature design notes
- Lume: `lume ls --format json` (name,status,locationName,diskSize.allocated,savedState); config ~/.config/lume/config.yaml vmLocations (home ~/.lume, external /Volumes/VMStorage/lume: 13 macOS VMs, 1 running ldmanager-update-test-2); delete = `lume delete <name> --storage <loc> --force`; VM dir = config.json + disk.img + nvram.bin
- Running VMs seen: lume run <name>; colima via limactl hostagent (3 profiles incl calvinci)
- Android: ~/.android/avd/<n>.avd + .ini; config.ini image.sysdir.1; stale *.lock files exist while not running -> use process list (-avd name / @name); system-images in ~/Library/Android/sdk/system-images/api/tag/abi
- iOS: xcrun simctl runtime list -j (key uuid; runtimeIdentifier, version, state, sizeBytes, deletable, lastUsedAt); delete: xcrun simctl runtime delete <uuid>
- planned rows: vms.machines (holdsData, never ticked; stale by last use), vms.downloads; android.snapshots (default_boot + cache, safe), android.emulators (holdsData), android.systemImages (unused, safe when stale); xcode.runtimes; xcode.simulatorCaches
- generic detection idea: find Virtualization bundles by content (disk.img+nvram.bin+config.json), .utm/.pvm/.vmwarevm/.vbox, in known tool configs incl. other volumes
## from ui-screens-b (worktree-agent-ae3c878e261c61641, 6428228)
1. StartupScreen.swift 110,152 hasPrefix("Login items") vs Core notes -> share constant
2. MenuBarPopover.count(in:of:"new") parses "N new" from StartupReport attention text -> core should expose count
3. SystemJunk panel header: use SystemJunkKindID.counted (exists in core-files-junk)
4. Fmt.ago/day/dayAndTime/count in Components/Layout.swift must return translated text (ui-rest did some)
5. Core values taken as %@: FilePhrases, kind.title.lowercased(), signing.word, StatsFormat, MaintenanceText.task
6. Component defaults Review/View/Search (ui-rest did)
7. AppModel.dataQuestion in Model/AppModel+Words.swift same text as DeveloperScreen dialog
- log titles "Empty Trash","Clean System Junk","Large & Old Files","Duplicates" unwrapped
## STATE: all agents done except core-protection-diskmap a5cc1436d1c77a2e5. To merge: a688355f83880b620, a463777931f84cec4, accf8279fc0cec450, ae3c878e261c61641
## VM findings on this Mac (2026-12-27)
- Lume: 13 macOS VMs 498G at /Volumes/VMStorage/lume (external USB SSD), 1 running
- Colima: `colima list` shows default(running), mrfixbuild, mrfixci(running), nimerpam-e2e; but data disks in ~/.colima/_lima/_disks also for colima-calvinci 23G, colima-cigreen 6.5G, colima-streamcore-ci 14G (no profile listed -> orphan disks?) verify
- raw QEMU: /Volumes/VMStorage/oarbank-windows/win.qcow2 39G, seo-demo-windows/win.qcow2 22G; Lima VMs on external under /Volumes/VMStorage/lima, seo-demo/lima, colima 106G
- installers: 2 macOS .ipsw (18G,24G), win11-arm64.iso 7.9G x2 (duplicate), virtio-win.iso x2
- tools: lume, limactl, colima, krunkit, qemu. No UTM/Parallels/VMware/VirtualBox/Tart
## from core-protection-diskmap (worktree-agent-a5cc1436d1c77a2e5, a23ecd4)
1. UI ProtectionModel.swift 227,229 use ProtectionFormat.plural -> counted keys; then delete plural
2. UI ProtectionModel 153-154, ProtectionScreen 95 wrap sentences around ProtectionFormat.list
3. engine skipped/failures fragments
4. Activity log matched by translated title (MaintenanceHistory.merged) -> language-independent id
5. VirusTotalVerdict.keyRefused compares stored note with translated constant
- dates en_GB in ProtectionFormat.day/time
## STATE: ALL 8 agents done. merge a688355f83880b620 a463777931f84cec4 accf8279fc0cec450 ae3c878e261c61641 a5cc1436d1c77a2e5 into languages
