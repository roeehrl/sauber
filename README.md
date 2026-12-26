# Sauber

A Mac cleaner for personal use. It shows what is using the disk, clears what is safe to
clear, and leaves everything else alone.

The disk is drawn as tiles, one per gigabyte, in four states: keep, worth a look, safe to
clear, free. One scan, one figure, one Clean button; every item says why it is safe and
shows the folder or the exact command Sauber runs.

## What it does

| Section | What it is for |
|---|---|
| Overview | One scan of the disk and one button that clears what is safe |
| System Junk | Logs, app caches, browser caches, updater leftovers |
| Developer | Package caches, Xcode data, stale build folders, containers, AI tool caches, git worktrees that are merged and left behind |
| Large & Old Files | Big files you have not opened in a long time; they go to the Trash |
| Duplicates | Identical files and near-identical photos; one copy always stays |
| Applications | Uninstall with everything an app left behind, reset, leftovers, updates |
| Startup Items | What runs at login and in the background, who signed it, on and off |
| Maintenance | The few maintenance tasks that still do something on current macOS |
| Disk Map | Every folder as a block, coloured by the same states |
| Protection | A security check: XProtect, app signatures, startup items, optional ClamAV |

Also: a menu bar item, a weekly scan, an MCP server for agents, a log of everything removed, and an updater that
verifies a release before it installs it.

## Requirements

macOS 27, Apple silicon. Xcode 27.2 (Swift 6.4) to build.

## Build and run

```sh
swift build                        # everything
swift test                         # the tests
scripts/build-app.sh               # dist/Sauber.app, ad hoc signed
scripts/ci.sh test                 # what CI runs
open dist/Sauber.app
```

```sh
.build/debug/SauberApp --demo              # the app on sample data; touches nothing
.build/debug/SauberApp --snapshot shots    # every screen drawn to a PNG
```

`scripts/build-app.sh` signs ad hoc unless `SIGN_IDENTITY` names a certificate. An ad hoc
build runs, but macOS forgets Full Disk Access on every rebuild and the helper tool cannot
be installed. Sign with a development or Developer ID certificate for daily use.

## The command line

The app carries a command, `Sauber.app/Contents/Resources/bin/sauber`:

```sh
sauber scan            # what a scan finds, as a table (--json for JSON)
sauber clean --dry-run # what a clean would remove, without removing it
sauber update --check  # whether a newer version exists
```

The weekly scan does not use it: its launch agent starts the app's own program with
`--scheduled-scan`, without a window, so that it has the app's Full Disk Access and its
notifications come from Sauber.

## Agents

Sauber is an MCP server: a coding agent or a chat assistant can scan, explain, clean and
change settings with it, and show in the window what it is doing. Connect one in Settings,
Agents, or add this to the client's list of servers:

```json
{ "mcpServers": { "sauber": {
    "command": "/Applications/Sauber.app/Contents/Resources/bin/sauber", "args": ["mcp"] } } }
```

A connected agent can do everything you can do in Sauber and is not asked again. So can any
program that runs as you and starts that command, with the access to the disk you gave Sauber.
What stays: a preview before a clean, an uninstall or emptying the Trash, a `confirm` for what
cannot be taken back, the checkpoint below, a **Stop** button while an agent works, and the switch in Settings that
turns it all off. [docs/mcp.md](docs/mcp.md) has the design.

## With LD Manager

[LD Manager](https://github.com/roeehrl/ldmanager) is the app for launch agents and daemons by
the same maker. Sauber lists what starts on its own and can turn it off or remove it; LD
Manager edits a job and says why one fails. With both installed, a job in Startup Items has
**Open in LD Manager**, and LD Manager sends you to Sauber for the app a job belongs to or
for what a removed app left behind. The two only open each other at the right place:

```text
sauber://startup?label=com.example.report
sauber://applications?bundle=com.example.app
```

## The Mac App Store edition

`EDITION=appstore scripts/build-app.sh` builds a sandboxed Sauber that follows Apple's rules
for the Mac App Store: it asks for your home folder once, starts no other program, and has no
helper tool, updater, Protection or maintenance tasks. [docs/app-store.md](docs/app-store.md)
says what differs and what is left to do before it can be submitted.

## Safety

- Only data that an app, a build or a download recreates is ever selected for you.
- Your own files go to the Trash, and Sauber remembers where they were so it can put them
  back. Caches are deleted.
- Every removal goes through one checkpoint that refuses protected places (keychains, mail,
  messages, photo libraries, cloud folders, virtual machine disks, SSH keys and more),
  whole top-level folders, and anything reached through a link.
- Nothing is removed from an app that is running.
- The root helper does a short, fixed list of jobs, for administrators of the Mac only, and
  checks its arguments again itself.
- Every clean is written to a log with each path and its size.

## Releasing

Releases are finished on the maintainer's Mac; no signing secret leaves it.

```sh
scripts/make-release-key.sh     # once: creates the release key pair
git tag v1.0.0 && git push --tags
scripts/release.sh v1.0.0       # build, sign, notarize, checksum, upload a draft release
scripts/update-check.sh v0.9.0  # prove that an older app updates itself
```

See [docs/plan.md](docs/plan.md) for the plan, [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)
for how the code is laid out, and `design/mockups/` for the approved mockups.
