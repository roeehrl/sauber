# Brief: mark Sauber's user-facing text for translation (one chunk)

Sauber is a Mac cleaner app (Swift 6, SwiftUI, SwiftPM, no third-party packages) in this git worktree. It is being translated into German, Spanish, French, Italian, Japanese, Brazilian Portuguese, Russian and Simplified Chinese. English text in the code is the key. Your job is ONLY to mark the text in your chunk of folders so that it can be translated. You do not translate anything.

First check that `Sources/SauberCore/Support/Localized.swift` and `scripts/strings.sh` exist in your worktree. If not, run `git merge languages` (the branch that has them) before anything else.

## How text becomes translatable

- `L("…")` (a public function in SauberCore, `func L(_ text: String.LocalizationValue) -> String`) returns the text in the user's language. It takes a string LITERAL, with interpolation: `L("Merged into \(name)")`. `SauberUI` already imports SauberCore.
- A literal given DIRECTLY to a SwiftUI API that takes `LocalizedStringKey` (`Text("…")`, `Button("…")`, `Label("…", systemImage:)`, `Toggle("…", …)`, `Picker("…", …)`, `.help("…")`, `.navigationTitle("…")`, `Section("…")`, `.accessibilityLabel("…")`, `TextField("…", …)`, `Menu("…")`, `.alert("…", …)`, `Link("…", …)`) is translated by SwiftUI already. Leave those as they are. But `Text(someStringVariable)`, `Text(verbatim:)`, and a literal that goes into a `String` parameter, property, variable, return value, array, tuple or ternary of type `String` is NOT translated: wrap it, `L("…")`.
- The build writes down every key it finds. After your edits, `scripts/strings.sh` must succeed.

## What to wrap

Every piece of English a person reads in the app: titles, row names, details, the "why" and "what happens" sentences, reasons something is blocked or skipped, notes, error messages shown to the user, button and menu titles passed as String, tooltips, notifications, onboarding text, settings labels, status lines, accessibility labels, sample-data text that describes things (not the made-up names).

## What NOT to wrap

- Identifiers and machine text: row/part/group IDs, dictionary and JSON keys, UserDefaults keys, file names, paths, bundle IDs, URLs, command names and arguments, environment variables, launchd labels, SF Symbol names, colour/asset names, regular expressions, date/number format patterns, log lines meant for a log file or for debugging, `fatalError`/`precondition`/assert messages.
- Evidence text that IS a command or a path ("docker image prune -f", "~/Library/Caches").
- Proper names kept the same in every language when they stand alone: Sauber, Docker, Xcode, Colima, Homebrew, ClamAV, LD Manager, macOS, Finder, GitHub, app names, tool names. (Inside a sentence they are simply part of the sentence.)
- Text for other programs rather than people: MCP tool/command names, their JSON fields and schema descriptions for agents; anything in `Sources/SauberCore/CLI`, `Sources/sauber`, `Sources/SauberHelper`; `CustomStringConvertible` debug descriptions.
- Tests. Do not edit anything under `Tests/`.

When unsure whether a person reads it in the app, look at where the value ends up. If it ends up on screen, wrap it.

## Rules for good keys

1. One sentence or label = one `L("…")`. Never build a sentence from translated fragments. If code joins literals with `+` to form one sentence, make it ONE literal (a long line is fine). Lists joined with " · " or ", " where each part stands alone are fine as separate keys.
2. Interpolate values, do not concatenate: `L("Sauber could not read \(name).")`. Interpolated values must be `String` or `Int`; convert others (`String(x)`, `x.path`). An Int becomes `%lld` in the key, a String `%@`, in the order they appear.
3. Counts: a text whose wording depends on a number must take that number as an `Int` interpolation, as ONE key in the "many" form, with no English pluralising in code. Replace patterns like `"\(n) file\(n == 1 ? "" : "s")"`, `n == 1 ? "1 item" : "\(n) items"`, or helpers that append "s", by `L("\(n) files")`. Then add the key and its English form for exactly one to `Localization/plurals/<your chunk name>.json`, a flat JSON object: `{"%lld files": "%lld file", "%lld items were skipped: %@, and more.": "%lld item was skipped: %@."}`. The key is exactly what the build extracts (`%lld` for each Int, `%@` for each String, literal `%` written as `%%`). Do not wrap the number in `ByteFormat.count(...)` first: `L` groups digits itself ("1,234"). If a text has two independent counts, split it into two keys if that reads naturally, otherwise keep one count as the Int and pass the other as an already-made String. Words like "it"/"them" chosen by a count belong inside the counted sentence: make the whole sentence the key.
4. A lowercase fragment that code later capitalises, or a sentence start that code appends to, is fine to keep as a fragment ONLY if it stands alone grammatically; otherwise restructure so whole sentences are keys. Keep the English output EXACTLY as it is today, character for character: the existing tests compare English text.
5. `static let x = "…"` → `static let x = L("…")` is fine. String-valued `enum` raw values that are shown to users: keep the raw value and add/adjust the display property to return `L("…")` per case.
6. If code compares a string to a literal (`blocked == "Unsaved work"`), wrap both sides the same way or, better, compare against a shared constant.
7. Do not change behaviour, public signatures used outside your chunk, IDs or tests. Do not reformat unrelated code. Follow the existing style (comments explain why, in plain words; no attribution lines or tool names anywhere).

## Finishing

1. `swift build 2>&1 | grep -E "error|warning: unre" | head -40` until clean.
2. `scripts/strings.sh` (it updates `Localization/Localizable.xcstrings` and `Localization/compiled`; it fails if a key in your plurals file is not in the code: fix the key).
3. `swift build --build-tests 2>&1 | tail -3` then `swift test --skip-build 2>&1 | grep -E "✘|Test run with" | head -40`. All tests must pass WITHOUT editing tests. If a test fails because English output changed, fix your code so the English is identical again.
4. Discard the generated catalog and compiled folders (they are regenerated after all chunks are merged): `git checkout -- Localization/Localizable.xcstrings Localization/compiled 2>/dev/null; git status --short`.
5. Commit ONLY your source edits and your `Localization/plurals/<chunk>.json` on your worktree's branch, with a plain message like "Mark the text of <chunk> for translation". No attribution lines. Do not push, do not merge, do not touch other folders.
6. Your final message: the branch name and commit hash, how many `L(` calls you added, the plural keys you added, anything you deliberately left unwrapped and why, and anything in another chunk's folder that needs a matching change (do not make it yourself).
