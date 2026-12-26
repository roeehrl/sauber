# The Mac App Store edition

The same code as the Sauber you download, with what Apple's rules for the Mac App Store do
not allow left out. `Edition` (`Sources/SauberCore/Edition/`) is the one place that says what
each edition has; everything else asks it.

```sh
EDITION=appstore scripts/build-app.sh    # dist/AppStore/Sauber.app, sandboxed
SAUBER_EDITION=appStore .build/debug/SauberApp --snapshot shots   # its screens, drawn
```

## What the rules ask

App Review Guidelines, 2.4.5: the app runs in the App Sandbox, never as root, updates only
through the App Store, installs nothing outside its bundle and starts nothing at login
without consent. In the sandbox a program sees its own data and the folders the person
chooses in an open panel. Full Disk Access opens nothing there.

## What differs

| Part | Direct | App Store |
|---|---|---|
| Access | Full Disk Access | The home folder, chosen once in an open panel and remembered with a security-scoped bookmark. Without it nothing is scanned, and the question comes back whenever macOS has forgotten the choice |
| Overview, Disk Map, Large & Old Files, Duplicates | All | Inside the home folder |
| System Junk | All | Caches and logs in the home folder. Nothing in `/Library` |
| Developer | All | Folders only. Rows that need `docker`, `brew`, `xcrun`, `git` and the like are not there: no other program is started. So no worktree rows |
| Applications | All | Apps and leftovers. No Updates tab |
| Startup Items | Switches and Remove | A list. Changing it takes `launchctl` |
| Maintenance | Tasks, weekly scan, helper, log | Called Activity: the log of what was removed, and nothing else |
| Protection | All | Not there |
| Helper tool, updater, `sauber` command, MCP server, weekly scan | Yes | No |
| Sauber's own data | `~/Library/Application Support/Sauber` | The same folder inside its container |

The bundle holds one program. Its entitlements are in `packaging/AppStore.entitlements`: the
sandbox, files the user selects, and bookmarks. It asks for no network access at all.

`ProcessRunner` refuses to start anything in this edition, in one place, so a scanner that
would ask a tool behaves as it does on a Mac where the tool is not installed.

## Not done yet

- **Tried once on a real Mac, 26 December 2026**: the open panel came up with the home folder
  selected, "Let Sauber In" granted it, the bookmark was saved in the container, and the first
  scan read the home folder (System Junk, Developer, 28 apps, 16 launch agents). Not tried: a
  clean or a move to the Trash from the sandbox, and a second start that restores the bookmark.
- **Removing apps** needs the Applications folder to be chosen as well. Apps installed from
  the App Store belong to root and cannot be removed by a sandboxed app at all.
- **Submitting**: an Apple Developer Program membership, a distribution certificate and
  provisioning profile, an installer package (`productbuild`), the App Store Connect record
  with a privacy policy address, screenshots and the age rating. Whether review accepts a
  cleaner that asks for the whole home folder is the reviewer's call; DaisyDisk and
  CleanMyMac ship editions that work this way.
- The two editions share one bundle identifier, so only one of them can be installed at a
  time. LD Manager finds either.
