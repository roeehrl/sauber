# Contributing to Sauber

Bug reports, fixes, clearer explanations and new things to find are all welcome.

## Setup

You need an Apple silicon Mac with Xcode 27.2. The app runs on macOS 15 and later, but
building it needs the current Xcode: it is built with the macOS 27 SDK, so that it looks and
behaves on the newest macOS as an app made for it.

```sh
git clone https://github.com/roeehrl/sauber && cd sauber
swift test                                  # the tests
.build/debug/SauberApp --demo               # the app on sample data; touches nothing
scripts/build-app.sh                        # dist/Sauber.app
```

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) says how the code is laid out and how to add
something to clean.

## Without touching your own files

`--demo` and the tests never read or change your files: tests build folders of made-up files
in a temporary place. Keep it that way, and never commit names, paths or pictures from your
own Mac.

## Pull requests

- One change each, with a sentence on what a user sees differently.
- `swift test` passes, and new logic comes with a test.
- Everything is removed through `CleanEngine`; nothing calls `removeItem` on its own.
- Only what an app makes again is selected for the user. If in doubt, show it unselected.
- Words in the app are short and plain. Assume the reader does not know what a cache is.
- No third-party packages without talking about it first.

Security problems: please follow [SECURITY.md](SECURITY.md) instead of opening an issue.

Contributions are licensed under the [Apache License 2.0](LICENSE), like the rest of Sauber.
Please follow the [Code of Conduct](CODE_OF_CONDUCT.md).
