# Sauber: feature map, design and build plan

Status: for approval. Nothing is built yet. Research was done on 25 Dec 2026 from public web sources;
items marked *(to test)* could not be confirmed from a primary source and need a check on this Mac.

Mockups: 21 clickable screens on the design canvas "Sauber GUI mockups". Their sources are in `sauber-design/project/`.

## 1. CleanMyMac today

- Current version is 5.7.7 (16 Dec 2026). It has been version 5 since the October 2024 redesign and runs on macOS 11 to 27.
- Sold as a subscription (about $40 a year) or a one-time licence (about $120). Scanning is free; cleaning needs a licence.
- Eight modules in the sidebar: Smart Care, Cleanup, Protection, Performance, Applications, My Clutter, Space Lens, Cloud Cleanup. Two personal pages (My Tools, My Activity) and a menu bar app sit beside them.
- Every module runs the same loop: start screen, scan, summary tiles, a "Manager" to review items, the action, a completion card.

## 2. Feature map: CleanMyMac to Sauber

| CleanMyMac | What it does | Sauber | Verdict |
|---|---|---|---|
| Smart Care | Five sub-scans behind one Run button | **Overview**: one scan, one figure, one Clean button | Improve |
| Cleanup: System Junk | 12 groups: caches, logs, language files, universal binaries, document versions, iOS backups, broken items | **System Junk**: logs, app caches, browser caches, updater leftovers, thumbnail caches | Adopt, narrower |
| Cleanup: Xcode Junk | DerivedData, device support, simulators | **Developer** | Adopt |
| Cleanup: AI Clutter | Caches and models of AI tools | **Developer**, AI tools group | Adopt |
| (not in CleanMyMac) | Package caches, build folders, containers | **Developer**: Gradle, uv, Go, CocoaPods, pnpm, npm, Cargo, Playwright; `node_modules`, `target`, `.venv`, `build`; Docker and Colima | Added. This is most of the space on this Mac |
| Cleanup: Mail Attachments | Deletes downloaded attachments | Mail downloads folder only, opt-in | Later |
| Cleanup: Trash Bins | Empties every Trash, preselected | Trash is shown, never preselected. You empty it | Changed |
| Protection: Malware Removal | Moonlock engine, real-time monitor | **Protection**: XProtect status and results, app signatures, startup items; optional ClamAV scan and VirusTotal lookups | Different. No real-time engine |
| Protection: Privacy | Browser data, recent items, Wi-Fi list | **Protection**, privacy traces | Adopt |
| Protection: Application Permissions | Lists and revokes app permissions | Link to System Settings | Not possible on macOS 27, see section 8 |
| Performance: Maintenance Tasks | DNS, Spotlight, permissions, snapshots, Mail | **Maintenance**: six tasks that still do something | Adopt, pruned |
| Performance: Login and Background Items | Two lists, remove only | **Startup Items**: one list with signer, command, schedule, date added, on/off | Improve |
| Applications: Uninstaller | Removes apps with their files | **Applications**: parts list per app, Uninstall and Reset | Improve. Reset was dropped by CleanMyMac |
| Applications: Updater | Sparkle and other updates | **Applications**, Updates tab | Adopt |
| Applications: Leftovers | Files of apps already removed | **Applications**, Leftovers tab | Adopt |
| My Clutter: Large & Old | Files over 50 MB, deleted permanently | **Large & Old Files**: over 1 GB by default, to the Trash | Adopt |
| My Clutter: Duplicates | Duplicate files | **Duplicates**: byte for byte, shows what a removal really frees | Improve |
| My Clutter: Similar Images | Near-identical photos | **Duplicates**, Similar photos tab | Adopt, last phase |
| My Clutter: Downloads | Downloads by source app | A filter in Large & Old Files | Folded in |
| Space Lens | Bubble map of folders | **Disk Map**: treemap coloured by the same states as the rest of the app | Improve |
| Menu | Eight monitor tiles | **Menu bar**: disk first, three live figures, alerts | Adopt, lighter. Stats already runs on this Mac |
| Smart Insights | Explains an item on request, in a popover | Written "Why it is safe" and "What happens" notes from the rule file | Different. Same text every time |
| Ignore List | Paths a scan skips | **Settings**, Exclusions | Adopt |
| My Activity, Health score | Stats and recommendations | Overview "Also checked", Maintenance "Recent activity" | Folded in |
| (not in CleanMyMac) | Scheduled scans | Weekly scan, report only | Added |
| (not in CleanMyMac) | Undo | Own files go to the Trash; Sauber keeps a put-back journal and a 30-day log | Added |
| App updates | The direct-download version updates itself | **Updates**: a daily opt-in check and a verified install, modelled on hopsesh (section 7) | Adopt |
| Cloud Cleanup, Email Cleanup, Browser Care, Screen Cleaning Mode, My Tools grid | | | Skipped |
| Licence, trial, paywall | | | Not needed |

## 3. GUI map: what CleanMyMac does and what Sauber does instead

| | CleanMyMac 5 | Sauber |
|---|---|---|
| Window | Custom chrome, one colour gradient per module, sidebar that collapses to an icon rail | Standard Mac window, graphite ground, grouped sidebar that shows each section's size |
| Start | 3D glass illustration, round Scan button at the bottom | The disk itself, drawn as tiles; Scan at the top right |
| Results | Sentence with the number, glass tiles with Review and a one-click action | One figure, the tile map, three rows, one Clean button at the bottom right |
| Review | "Manager" sheet: categories, groups, items; info in tooltips | Kinds, items, and an inspector that says why an item is safe and what happens to it |
| Selection | Smart Selection menu per group | Only data that rebuilds itself is preselected; "Stale only / Everything" in Developer |
| Finish | "Cleanup complete!" card with View Log, Review Remaining, Done | "Sauber." with before and after, the log, and what is left to look at |
| Colour | A hue per module | One accent. State is carried by fill: solid, outlined, slate, dim |
| Motion | 3D animation, parallax, sound | One sweep across the tiles while scanning; honours Reduce Motion |

What reviewers criticise in CleanMyMac, and the answer here: distracting animation (almost none), CPU use while open (no ambient animation), no undo (Trash plus journal), Reset removed (kept), unexplained terms (the inspector), "found N GB" pressure (a "Keep" and "Worth a look" state, nothing preselected that holds data).

## 4. Design

- **Signature:** one tile is one gigabyte. 995 tiles show the whole disk in four states: Keep, Worth a look, Safe to clear, Free. The same states colour the Disk Map, the sidebar meter and the menu bar.
- **Look:** dark first, because this Mac runs in Dark appearance. A light variant is drawn. System font, one mint accent, amber for "look at this", coral for destructive actions.
- **Rule for every screen:** one sentence with the number at the top, one primary action at the bottom right, the selection total beside it.
- **Updates are quiet:** a link at the foot of the sidebar and a row in the menu bar popover, never a dialog.
- **Every row shows its evidence:** the folder, or the exact command Sauber will run.
- **Original work:** it shares CleanMyMac's features, not its artwork, colours or layout.
- Window mockups are drawn at 1280 x 820. The real window will resize down to about 1100 x 700.

## 5. Safety rules

1. Only data that an app, a build or a download can recreate is ever preselected. Anything that holds data (volumes, session history, old installers) is shown unselected.
2. Your own files go to the Trash and into a put-back journal. Caches are deleted, since trashing them frees nothing.
3. Use the owning tool before `rm`: `xcrun simctl delete`, `go clean -cache`, `uv cache clean`, `pnpm store prune`, `docker image prune`.
4. Skip anything that belongs to a running app. Stop the Gradle daemon before touching its cache; require Xcode closed for DerivedData.
5. Fail closed. If a check errors or times out, the item is left alone.
6. Validate every path: absolute, no `..`, no symlink into a protected place. A fixed never-touch list covers Keychains, Mail, Messages, Photos libraries, iCloud Drive, VM and container disk images, `~/.m2`, Rust toolchains and Apple's own containers.
7. The root helper exposes a handful of named tasks, checks the caller's code signature and repeats the path checks itself.
8. Every clean writes a log of each path and size.
9. During development each cleaner runs report-only against this Mac and is compared with a manual scan before it may delete.

## 6. Architecture

- Swift 6 and SwiftUI, macOS 27 only, built with Xcode 27. Not sandboxed. Fixed bundle ID and install path, so macOS keeps its permissions between builds.
- Releases are signed with your Developer ID identity and notarized, as hopsesh's are. Day-to-day builds use Apple Development.
- **SauberCore** (Swift package, testable without the app):
  - *Scanner*: directory walker on `getattrlistbulk`, allocated sizes, hard links counted once, clone-aware "frees" figure.
  - *Rules*: one data file. Each rule has an id, paths or a command, a state (keep, look, safe), a running-app guard and its explanation text.
  - *Cleaners*: delete, move to Trash, or run a tool's own command; all go through the path checks and the journal.
  - *Apps*: leftover finder (bundle ID, team ID, container metadata), update checks (Sparkle feeds, App Store lookup, Homebrew casks).
  - *Startup*: launchd plists, background-item records, items bundled in apps; signature checks.
  - *Duplicates*: size, then first and last blocks, then full hash; similar photos through Vision feature prints.
  - *Protection*: XProtect version, Remediator results from the system log, code-signature checks, ClamAV wrapper, VirusTotal hash lookup.
  - *Stats*: processor, memory and network counters for the menu bar.
  - *Updater*: release check, download, the four verifications, app swap and reopen (section 7).
- **App**: one SwiftUI view per screen, `Canvas` for the tile map and treemap, `MenuBarExtra` for the popover, a `Settings` scene.
- **Helper**: a small root daemon registered with `SMAppService`, reached over XPC, for snapshot thinning, DNS flush, Spotlight reindex, disk verify, permission reset and system log folders.
- **Schedule**: a launch agent that runs a report-only scan weekly and posts a notification.
- **Command line**: `sauber scan --json` and `sauber clean --dry-run`, which also serve as the test harness, and `sauber update`.
- Code to study, not copy blindly: Mole (rules and safety history, GPL), Pearcleaner (uninstaller and helper, source-available), Radix (treemap and clone-aware sizes, MIT), fclones (duplicate pipeline, MIT), Stats (monitors, MIT), kondo (build-folder detection, MIT). GPL code is fine in an app that is never distributed.

## 7. Self-update, modelled on hopsesh

**What hopsesh does** (read from its source on this Mac):

- It asks once whether it may check GitHub daily. After a yes it checks at most once a day and fetches only the release list. "Check now" always works.
- A newer release shows as a quiet link. Settings, Updates has **Install and restart**.
- Before installing it verifies four things, in order:
  1. `checksums.txt` is signed with the release key that is compiled into the app.
  2. The download's SHA-256 is in that list.
  3. The new app has a valid code signature from the same Apple team as the running one.
  4. Gatekeeper accepts it, which means it is notarized.
- It copies the new app next to the old one and swaps them with one rename. If that fails, the old app goes back. Then it reopens and restores what was open.
- A build without the release key can check but never install.
- Releases are finished on the maintainer's Mac: built from the tag, signed with Developer ID, notarized, stapled, and `checksums.txt` signed with a key that never leaves the machine. A second script proves that an older app updates itself.

**What Sauber does.** The same, step for step:

| Step | In Sauber |
|---|---|
| Ask | One question at the foot of the sidebar before the first scan: "Check GitHub daily for new versions?" |
| Check | At most once a day, release list only; **Check Now** in Settings |
| Notice | A link at the foot of the sidebar and a row in the menu bar popover. Never a dialog |
| Install | **Install and Restart** in Settings, Updates. The four checks are listed and tick off as they pass |
| While busy | If a scan, a clean or anything else that changes the disk is running, the install waits for it, with "Install now" as the override |
| Swap | New app beside the old one, one rename, old app restored on failure |
| After | Sauber reopens in the section you were in. If there was a scan it scans again, so nothing is listed that is no longer there; what the old scan found is not kept. The activity log records the update |
| Command line | `sauber update`, with `--check`, `--yes` and `--json` |

**Where Sauber differs, because it holds more privilege than hopsesh:**

- *Signing.* Full Disk Access and the root helper are tied to the app's bundle ID and Apple team. Release builds therefore use your Developer ID identity and notarization. Day-to-day builds can check but not install.
- *Helper.* After an update Sauber compares the helper's version with its own and restarts the helper if they differ.
- *Rules.* Cleaning rules ship inside the app, so they change only with a verified update. Nothing else is downloaded.
- *Release key.* Sauber gets its own key pair, separate from hopsesh's.

**Releasing a version:**

1. Tag the commit.
2. `scripts/release.sh v1.5.0` on this Mac builds from the tag, signs, notarizes, staples, makes the disk image, writes and signs `checksums.txt`, and uploads everything to a draft GitHub release.
3. You publish the draft.
4. `scripts/update-check.sh v1.4.2` puts the older app in a temporary folder, lets it update itself and checks the result.

**Open choice: where release files live.** hopsesh's repository is public, so its app reads releases without signing in. Sauber has three options:

| Option | Effect |
|---|---|
| Private repository, read with a token (recommended) | Nothing is public. Needs a read-only GitHub token, kept in the Keychain; the daily request is then signed in as you |
| Private source, public releases-only repository | No token anywhere, but anyone can download the app |
| Public repository | The same as hopsesh |

A public download counts as distribution. That matters if Sauber reuses GPL code, which is fine only while the app stays private (section 6).

## 8. Risks to test first on this Mac

- **Full Disk Access.** macOS 27 gives no way to ask for it or detect it, and 27.3 adds a longer approval path with folder-limited grants. Sauber probes the folders it needs before each scan and degrades per section. This Mac reports 27.0. *(to test)*
- **App permissions.** Apps can no longer read the permissions database on macOS 27, so CleanMyMac's Application Permissions tool has no equivalent. `tccutil list` is new in 27 and may help. *(to test)*
- **Startup item switches.** `launchctl disable` covers launch agents and daemons. Where macOS lets only the user change an item, the switch opens Login Items in System Settings with the item named. *(to test)*
- **XProtect results** stay in the system log for under a day, so Sauber stores what it reads.
- **DNS flush** is reported to refuse the usual signal on macOS 27 even from root. *(to test)*
- **Scan speed.** Target: under a minute for the home folder. Needs measuring.
- **ClamAV** is a second opinion, not a guard; its coverage of Mac malware is limited.
- **Signing.** The helper and Full Disk Access need a stable signature; ad hoc signing loses permissions on every build.
- **Updating a privileged app.** Full Disk Access and the helper registration should carry over an update, because the bundle ID and Apple team stay the same. *(to test)*
- **Install location.** Sauber can replace itself only in a folder it can write to, such as `/Applications`. A copy run straight from a disk image refuses to update and says why.
- **Release key.** If it is lost, installed copies cannot verify new releases and need a manual reinstall, so it needs a backup. If it leaks, that alone cannot push an update: the Apple team and notarization checks must pass too.
- Dropped because they no longer work or do harm: periodic scripts (removed in macOS 15), Launch Services and font-cache rebuilds, "free up RAM", purgeable-space tricks.

## 9. Build phases

Each phase ends with something you can run and judge.

1. **Shell and updater.** Window, sidebar, design tokens, light and dark, tile map fed by real volume figures. Also the release script, the release key and Settings, Updates, so every later phase reaches you as an update.
2. **Scan and report.** Scanner, rules, Overview, System Junk and Developer in report-only mode. Compare against the manual scan of 25 Dec.
3. **Clean.** Cleaners, journal, log, the finished-cleaning screen. First real deletions, starting with package caches.
4. **Files.** Large & Old Files, Duplicates, Disk Map.
5. **Apps.** Applications (uninstall, reset, leftovers, updates) and Startup Items.
6. **System.** Helper and its refresh after an update, Maintenance, schedule, menu bar, Settings, first-run screen.
7. **Protection and polish.** Security check, ClamAV, privacy traces, similar photos, app icon, accessibility and performance passes.

## 10. Main sources

- MacPaw: macpaw.com/support/cleanmymac/knowledgebase (about 60 articles and their screenshots), macpaw.com/cleanmymac/whats-new
- Reviews: macstories.net, 9to5mac.com, macworld.com, tidbits.com, thesweetbits.com, nektony.com
- macOS behaviour: Apple's macOS 27 and 27.3 release notes, eclecticlight.co, mjtsai.com
- hopsesh, read on this Mac: `internal/update`, `scripts/release-sign.sh`, `scripts/app-update-check.sh` and its Updates pane
- Open source: github.com/tw93/Mole, github.com/alienator88/Pearcleaner, github.com/colinvkim/radix, github.com/pkolaczk/fclones, github.com/exelban/stats, github.com/tbillington/kondo, github.com/objective-see/KnockKnock
