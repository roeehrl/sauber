# Packaging

Files the build script puts into `Sauber.app`.

| File here | Goes to | What it is |
|---|---|---|
| `io.github.roeehrl.sauber.helper.plist` | `Contents/Library/LaunchDaemons/` | The launchd job of the root helper. The app registers it with `SMAppService.daemon(plistName:)` |

The job names its program relative to the app (`BundleProgram`), so the build script must also put:

- the `SauberHelper` executable at `Contents/MacOS/SauberHelper`
- the `sauber` command at `Contents/Resources/bin/sauber` (the weekly scan's launch agent runs it)

The helper answers only code signed by its own developer team, and the app only talks to a
helper signed by its team. Sign the helper, the command and the app with the same identity.
An ad hoc build has no team: the app then shows the helper as not available, and a helper
started anyway refuses every connection.

The file name must stay `<AppInfo.helperLabel>.plist`, and the label and Mach service inside
it must be `AppInfo.helperLabel`.
