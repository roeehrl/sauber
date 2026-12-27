# Translations

Sauber is written in English and translated into German, Spanish, French, Italian, Japanese,
Brazilian Portuguese, Russian and Simplified Chinese. The app follows the Mac's language.

## How it works

- The English text in the code is the key. `L("Merged into \(name)")` (in SauberCore) returns
  it in the user's language. A literal given straight to SwiftUI (`Text("…")`, `Button("…")`,
  `.help("…")`) is translated by SwiftUI itself. A literal that goes into a `String` is not:
  wrap it in `L`.
- `Localization/Localizable.xcstrings` holds every key and its translations.
- `scripts/strings.sh` builds Sauber, which writes down every key the code uses, updates the
  catalog and compiles it into `Localization/compiled/<language>.lproj`. The tests read those
  folders and `scripts/build-app.sh` puts them into the app. Run it after changing any text
  and commit the catalog and the compiled folders.
- `scripts/translations.py export|import|check` moves translations in and out of the catalog
  as JSON, for a translator who does not use Xcode.
- `SAUBER_LANGUAGE=de` runs Sauber in a language whatever the Mac is set to.

## Writing text that can be translated

1. One sentence or label is one key. Do not join translated fragments into a sentence.
2. Put values in with interpolation. A `String` becomes `%@` in the key, an `Int` `%lld`.
3. A text whose wording depends on a count takes the count as an `Int`, in the form for many:
   `L("\(files) files")`. Add the key and its English for exactly one to a file in
   `Localization/plurals/` (`"%lld files": "%lld file"`). Each language then has its own forms;
   Russian has four.
4. Where English uses one word for two things, the second gets a key that says which it is,
   `L("Clear (nothing wrong)")`, and `Localization/english.json` says how it reads in English.
   The words in brackets never reach the screen.
5. Not translated: identifiers, paths, commands, product and tool names, and what programs
   read (the `sauber` command's own messages, MCP tool names and descriptions).
6. Dates go through `LocalDate`, sizes through `ByteFormat`; both follow the language.
   Sentences are joined with `Localization.gap`, which is empty in Japanese and Chinese.

Tests run in English and compare the English text, so English output must not change by
accident.

## Adding a language

Add its code to `Localization.languages` and to `LANGUAGES` in `scripts/translations.py`,
export the keys, translate, import, run `scripts/strings.sh`.
