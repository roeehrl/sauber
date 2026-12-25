# Packaging

Files the build script puts into `Sauber.app`.

| File here | Goes to | What it is |
|---|---|---|
| `io.github.roeehrl.sauber.helper.plist` | `Contents/Library/LaunchDaemons/` | The launchd job of the root helper. The app registers it with `SMAppService.daemon(plistName:)` |

The job names its program relative to the app (`BundleProgram`), so the build script must also put:

- the `SauberHelper` executable at `Contents/MacOS/SauberHelper`
- the `sauber` command at `Contents/Resources/bin/sauber`

The weekly scan's launch agent is not in here: the app writes it to `~/Library/LaunchAgents`
when the scan is switched on. It runs the app's own program, `Contents/MacOS/Sauber
--scheduled-scan`, because macOS ties Full Disk Access and notifications to that one.

The helper answers only code signed by its own developer team, does its tasks only for
administrators of the Mac, and the app only talks to a helper signed by its team. Sign the helper, the command and the app with the same identity.
An ad hoc build has no team: the app then shows the helper as not available, and a helper
started anyway refuses every connection.

The file name must stay `<AppInfo.helperLabel>.plist`, and the label and Mach service inside
it must be `AppInfo.helperLabel`.
