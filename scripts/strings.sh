#!/usr/bin/env bash
# Bring the translations up to date with the code.
#
#   scripts/strings.sh
#
# 1. builds Sauber, which writes down every piece of text the code shows (Text("…"),
#    L("…"), String(localized:));
# 2. adds new text to Localization/Localizable.xcstrings and marks text that is gone as
#    stale; translations that are there stay;
# 3. compiles the catalog into Localization/compiled/<language>.lproj, which the tests read
#    and scripts/build-app.sh puts into the app.
#
# Run it after changing any text. Commit the catalog and the compiled folders.
#
#   scripts/strings.sh --check    fails if the catalog or the compiled folders are out of date
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CATALOG="Localization/Localizable.xcstrings"
OUT="Localization/compiled"
CHECK="${1:-}"

say() { printf '==> %s\n' "$*"; }

[ -f "$CATALOG" ] || printf '{\n  "sourceLanguage" : "en",\n  "strings" : {\n\n  },\n  "version" : "1.0"\n}\n' > "$CATALOG"

say "Building, to collect the text"
swift build >/dev/null
DATA=()
while IFS= read -r file; do DATA+=("$file"); done < <(
  find .build/out/Intermediates.noindex/Sauber.build/Debug -name '*.stringsdata' \
    \( -path '*/SauberCore-*.build/*' -o -path '*/SauberUI-*.build/*' -o -path '*/SauberApp-*.build/*' \) | sort)
[ "${#DATA[@]}" -gt 0 ] || { echo "strings: the build wrote no .stringsdata files" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/sauber-strings.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
cp "$CATALOG" "$WORK/Localizable.xcstrings"

say "Updating the catalog from ${#DATA[@]} files"
xcrun xcstringstool sync "$WORK/Localizable.xcstrings" --stringsdata "${DATA[@]}"

# English forms for one and many: Localization/plurals/*.json maps a key with a count in it
# ("%lld files") to how it reads for one ("%lld file").
python3 - "$WORK/Localizable.xcstrings" Localization/plurals <<'PY'
import glob, json, sys
path, folder = sys.argv[1], sys.argv[2]
catalog = json.load(open(path, encoding="utf-8"))
strings = catalog["strings"]
missing = []
unit = lambda value: {"stringUnit": {"state": "translated", "value": value}}
for name in sorted(glob.glob(folder + "/*.json")):
    for key, one in json.load(open(name, encoding="utf-8")).items():
        if key not in strings:
            missing.append(f"{name}: {key}")
            continue
        strings[key].setdefault("localizations", {})["en"] = {"variations": {"plural": {"one": unit(one), "other": unit(key)}}}
# Two meanings that English writes the same way have two keys. The second carries what it
# means in brackets, and Localization/english.json says how it reads in English.
for key, text in json.load(open(folder + "/../english.json", encoding="utf-8")).items():
    if key not in strings:
        missing.append(f"english.json: {key}")
        continue
    strings[key].setdefault("localizations", {})["en"] = unit(text)
json.dump(catalog, open(path, "w", encoding="utf-8"), ensure_ascii=False, indent=2, sort_keys=True, separators=(",", " : "))
open(path, "a").write("\n")
if missing:
    print("strings: these keys in Localization/plurals are not in the code:\n  " + "\n  ".join(missing), file=sys.stderr)
    sys.exit(1)
PY

say "Compiling"
mkdir -p "$WORK/compiled" "$WORK/c"
# A key that carries its meaning in brackets must never reach the screen: where a language has
# no translation for it yet, the compiled files get the English.
python3 - "$WORK/Localizable.xcstrings" "$WORK/c/Localizable.xcstrings" Localization/english.json <<'PY'
import json, sys
catalog = json.load(open(sys.argv[1], encoding="utf-8"))
languages = {l for entry in catalog["strings"].values() for l in entry.get("localizations", {})} - {"en"}
for key, text in json.load(open(sys.argv[3], encoding="utf-8")).items():
    entry = catalog["strings"].get(key)
    if entry is None:
        continue
    for language in languages:
        entry.setdefault("localizations", {}).setdefault(language, {"stringUnit": {"state": "translated", "value": text}})
json.dump(catalog, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False)
PY
xcrun xcstringstool compile "$WORK/c/Localizable.xcstrings" --output-directory "$WORK/compiled"
# English needs a folder even when nothing in it differs from the code.
mkdir -p "$WORK/compiled/en.lproj"
[ -n "$(ls "$WORK/compiled/en.lproj")" ] || printf '/* English is the text in the code. */\n' > "$WORK/compiled/en.lproj/Localizable.strings"

if [ "$CHECK" = "--check" ]; then
  diff -q "$WORK/Localizable.xcstrings" "$CATALOG" >/dev/null && diff -rq "$WORK/compiled" "$OUT" >/dev/null \
    || { echo "strings: the translations are out of date; run scripts/strings.sh and commit the result" >&2; exit 1; }
  say "Up to date"
  exit 0
fi

cp "$WORK/Localizable.xcstrings" "$CATALOG"
rm -rf "$OUT"
cp -R "$WORK/compiled" "$OUT"
say "$(xcrun xcstringstool print "$CATALOG" | wc -l | tr -d ' ') pieces of text; languages: $(ls "$OUT" | sed 's/\.lproj//' | tr '\n' ' ')"
