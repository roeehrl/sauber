# Sauber: how the code is laid out

Sauber is a native Mac app (Swift 6, SwiftUI). It runs on macOS 15 and later and is built
with the current Xcode and the macOS 27 SDK. This page is the working agreement for anyone
adding to it.

Sauber is for everyone with a Mac, not only for people who build software. Write for a reader
who does not know what a cache is, and keep what only developers have (`Sections/Developer`)
out of sight until a scan has found some of it.

## How it looks

- One tile is one gigabyte. The tiles show the whole disk in four states: keep, worth a look,
  safe to clear, free. The Disk Map, the bar in the sidebar and the menu bar use the same four.
- One sentence with the number at the top of a screen, one main button at the bottom right.
- One accent colour, mint. Amber means "look at this", coral is for what removes something.
  State is shown by how a tile is filled, not by colour alone.
- Almost no motion: one sweep over the tiles during a scan, none with Reduce Motion.
- An update is a quiet line in the sidebar and the menu bar, never a dialog.

## Choices worth knowing

- macOS gives no way to ask for Full Disk Access or to read whether it was given. Sauber tries
  the folders it needs before a scan, and each section says what it could not read.
- Apps cannot read other apps' permissions, so there is no screen for them.
- Left out because they do nothing any more or do harm: periodic scripts, rebuilding the font
  cache or Launch Services, "freeing up" memory, tricks with purgeable space.
- If the release key is lost, installed copies refuse every later release and have to be
  installed again by hand, so it needs a backup. A leaked key alone cannot push an update: the
  signature of the same Apple team and Gatekeeper are checked too.

## Targets

| Target | What it is | May import |
|---|---|---|
| `SauberCore` | The engine: scanning, safety checks, cleaning, rules, updates. No UI | Foundation, AppKit, system frameworks |
| `SauberUI` | The design system, every screen, and the models behind the screens | SauberCore, SwiftUI |
| `SauberApp` | The app's scenes and start-up. Thin | SauberUI |
| `sauber` | The command line | SauberCore |
| `SauberHelper` | The root helper that launchd starts | SauberCore |

No third-party packages. Everything is in the Swift 6 language mode with complete concurrency
checking. `SauberUI` and `SauberApp` are compiled with `MainActor` as the default isolation,
so views and models are on the main actor without annotations; mark a type `nonisolated`
when it must be usable off the main actor. `SauberCore` has no default isolation: its `async`
functions run off the main actor, which is where disk work belongs.

## The pieces you build on

**In `SauberCore`**

- `SystemEnvironment` (`Support/`): the home folder, the root, running apps, tools, the clock.
  Never use `FileManager.default.homeDirectoryForCurrentUser`, `NSHomeDirectory()` or a
  literal `/Users/...` in a scanner: take the environment, so tests can point you at a folder
  of fixtures. `env.expand("~/Library/Caches")`, `env.display(url)`, `env.tool("docker")`,
  `env.isRunning(bundleID)`, `env.isDemo`.
- `AppContext`: what every part is handed: `env`, `settings` (a `SettingsStore`), `log`
  (`ActivityLog`), `journal` (`TrashJournal`), `engine` (`CleanEngine`), `helper`
  (`PrivilegedHelper`), `paths`. `AppContext.fixture(home:)` for tests.
- `FSScan` (`FS/`): `walk`, `measure`, `measure(all:)`, `children`, `exists`, `isFolder`,
  `isReadable`. Sizes are space on disk. It never follows a symlink and never opens a file.
- `ProcessRunner`: runs a tool with an argument list and a timeout. There is no shell.
- `PathSafety` and `CleanEngine` (`Cleaning/`): **the only way anything is removed.** Build
  `CleanRequest`s and call `context.engine.run(requests, dryRun:)`. The engine checks every
  path, refuses protected places, skips work whose app is open, writes the log, and journals
  what it moves to the Trash. Never call `FileManager.removeItem` or `trashItem` yourself.
- `Rule`, `CleanItem`, `RuleEvaluator` (`Rules/`): things to clean, written as data. A rule
  says where the data is, how it is removed, whether it is selected for the user, and the
  words that explain it. Add rules as Swift values in your own folder.
- `SauberSettings` / `SettingsStore`: every setting. If you need a new one, say so in your
  report rather than editing the file; use the ones that exist.
- `PrivilegedHelper` / `HelperTask` (`Helper/PrivilegedHelper.swift`): the fixed list of jobs
  the root helper does. Call `context.helper.run(.dumpBackgroundItems)` and so on. When the
  helper is not installed the call throws: handle that and say what the user is missing.
- `ByteFormat`, `VolumeInfo`, `AppInfo`, `AppPaths`.
- `SectionReport` / `CleanableReport` (`Model/`): what every section's scan result offers the
  Overview and the command line.

- `Companions/LDManager.swift`: the link to a job in LD Manager, and where to get it. The two
  apps only open each other at a place; neither acts on a link.
- `Agents/`: the relay behind `sauber mcp`, the socket and its secret, and the opening of the
  Model Context Protocol. See [mcp.md](mcp.md).

**In `SauberUI`**

- `Agents/`: the MCP server. **A new action needs a command**: add a line to `AgentCommands`
  whose `covers` names the model's function, or a reason to the exceptions in
  `AgentParityTests`. The test fails until you do. A new screen or pane goes into `AgentScreen`,
  a new setting into `AgentSetting`.
- `Theme` via `@Environment(\.theme) private var t`: every colour. Never write a colour
  literal in a screen.
- Components (`Components/`): `SBButton`, `SBIconButton`, `SBRowLink`, `SBCheckbox`,
  `SBSwitch`, `SBSegmented`, `SBSearchField`, `SBMenuButton`, `Pill`, `Eyebrow`, `IconTile`,
  `Panel`, `Hairline`, `KeyValueList`, `Spinner`, `SizeBar`, `StatusDot`, `TileMap`, `Legend`,
  `Swatch`, `ScreenScaffold`, `SummaryLine`, `FooterBar`, `PanelHeader`, `SmallPanelHeader`,
  `TwoLine`, `NoteBlock`, `InspectorHeader`, `Inspector`, `SBTable`/`SBColumn`, `Num`, `Fmt`,
  `SBIcon`/`Icon`. Use them; do not restyle them in place. If one is missing something, add
  a new view in your own folder and say so in your report.
- `AppModel` via `@Environment(AppModel.self) private var app`: the selection
  (`app.selection = .developer` navigates), the scan phase, the volume, `app.units`,
  `app.openSettings(.updates)`, and the model of every section (`app.developer`, ...).
- `SectionModel` / `CleaningSectionModel` (`Model/SectionModel.swift`): the contract between
  a section and the Overview.
- `Snapshot` (`Snapshot/`): draws every screen with sample data to a PNG.

## Adding or finishing a section

Every section has the same four parts. Placeholders for all of them exist and compile; a
section is finished by replacing the placeholders in its own folders.

1. **`Sources/SauberCore/Sections/<Name>/`**: a `<Name>Report` (`Sendable`, `Codable`,
   conforming to `SectionReport`) and a `<Name>Scanner` with
   `init(context: AppContext)` and `func scan(progress: @escaping @Sendable (String) -> Void) async -> <Name>Report`.
   The scanner only reads. `static func demo() -> <Name>Report` returns the sample data of
   the made-up Mac below, so the demo and the pictures agree with each other.
2. **`Sources/SauberUI/Screens/<Name>/<Name>Model.swift`**: an `@Observable final class`
   conforming to `SectionModel` (or `CleaningSectionModel`). It owns the report, the user's
   selection and the section's actions. `scan()` sets `phase = .scanning("what it is looking at")`
   as it goes and `.ready` at the end. `loadDemo()` loads `Report.demo()` synchronously.
   When `context.isDemo` is true, actions change the model only and never touch the disk.
3. **`Sources/SauberUI/Screens/<Name>/<Name>Screen.swift`**: the screen, built from the
   components. Keep the type name: the main window refers to it.
4. **`Tests/SauberCoreTests/<Name>/`**: tests with Swift Testing (`import Testing`). They
   build a folder of fixtures in a temporary directory, point `AppContext.fixture(home:)` at
   it, and check what the scanner finds and what a clean removes.

Rules of the road:

- **Stay in your folders.** Do not edit files outside the folders you were given. If you
  need a change elsewhere, describe it in your report and work around it for now.
- **Keep the contract.** Type names, initialisers and members that placeholders declare are
  used by other parts. Add to them freely; do not rename or remove them.
- **Every row shows its evidence**: the folder it is in, or the exact command Sauber runs.
- **Only data that rebuilds itself is selected for the user.** Anything that holds data is
  shown unselected, with a "Holds data" pill.
- **The user's own files go to the Trash** (`CleanMethod.trash`). Caches are deleted.
- **Prefer the owning tool** over removing files: `xcrun simctl delete`, `go clean -cache`,
  `docker image prune`.
- **Fail closed.** If a check errors or times out, leave the thing alone and say so.
- **Degrade, do not fail.** A folder that cannot be read without Full Disk Access is
  reported as such; the rest of the scan goes on.
- **It runs on macOS 15.** What only a newer macOS has goes behind `if #available` in one
  helper that says what an older system gets instead (`sbLineHeight` in `Theme.swift`,
  `observing` in `Model/Observing.swift`), not at each place it is used. The same holds for
  a command-line tool's newer options: try them, and fall back to what macOS 15 has.

## Looking at a screen

```sh
swift build
.build/debug/SauberApp --snapshot snapshots Developer   # writes snapshots/Developer.png
```

The names are Main, Ready, Scanning, Done, SystemJunk, Why, Developer, LargeFiles, Duplicates,
Applications, Startup, Maintenance, DiskMap, Protection, Onboarding, Light, MenuBar, Settings,
Agents, Updates, UpdateInstalling and UpdateDone. A window is drawn at 1280 × 820 points,
twice that in pixels. `SAUBER_EDITION=appStore` draws the App Store edition's.

`.build/debug/SauberApp --demo` opens the app on the same sample data, and
`--demo --developer` on a Mac with development tools. Its scan and its clean play in a few
seconds and touch nothing.

`demo/make.sh` makes the pictures and films of the README and the site from the same sample
data (`Sauber --film` draws the moments, `demo/Compose.swift` cuts them together). After a
change to a screen they show, run `demo/make.sh all` and `demo/make.sh install`, and look at
what changed. The moving parts read `stillMoment` from the environment, so a frame is the same
every time.

### The made-up Mac

The sample data is one ordinary Mac: a 494.4 GB disk with 41.2 GB free, 28.4 GB safe to clear
and 24.6 GB worth a look. It has films, photos, downloads and apps, and nothing of a
developer's. The Developer picture and `--developer` are a second Mac, with a bigger disk and
development tools.
Names of apps, companies and files are invented, apart from the browsers and Apple's own apps.
Keep it that way: nothing in it may come from a real person's Mac.

## Writing style in the app

Short, plain sentences. Say what a thing is and what happens to it. No exclamation marks,
no "optimise", "boost" or "junk found!". Sizes as Finder shows them. Dates as "3 Mar 2025",
"Today, 09:12". Buttons name their action: "Clean 18.6 GB", "Move 3 to Trash".
