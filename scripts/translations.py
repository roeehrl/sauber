#!/usr/bin/env python3
"""Move translations in and out of Localization/Localizable.xcstrings.

  scripts/translations.py export <language> <folder> [--size N]
      writes <folder>/<language>-NN.json: the keys that have no translation in that
      language yet, N to a file, each with its English text and, where the wording
      depends on a count, the English form for one.

  scripts/translations.py import <language> <file>...
      puts translations from such files back. A plain string is the translation; an object
      {"one": …, "few": …, "many": …, "other": …} gives the forms a count needs.

  scripts/translations.py check
      lists, per language, keys without a translation and translations whose
      placeholders (%@, %lld, …) do not match the English.

Run scripts/strings.sh after an import to compile the result.
"""
import json, re, sys
from pathlib import Path

CATALOG = Path(__file__).resolve().parent.parent / "Localization" / "Localizable.xcstrings"
LANGUAGES = ["de", "es", "fr", "it", "ja", "pt-BR", "ru", "zh-Hans"]
PLACEHOLDER = re.compile(r"%(?:\d+\$)?(?:lld|ld|d|@|f|%)")


def load():
    return json.loads(CATALOG.read_text(encoding="utf-8"))


def save(catalog):
    CATALOG.write_text(json.dumps(catalog, ensure_ascii=False, indent=2, sort_keys=True, separators=(",", " : ")) + "\n", encoding="utf-8")


def live(catalog):
    """The keys the code still uses, in order."""
    return [k for k, v in sorted(catalog["strings"].items()) if k.strip() and v.get("extractionState") != "stale" and v.get("shouldTranslate", True)]


def english_one(entry):
    plural = entry.get("localizations", {}).get("en", {}).get("variations", {}).get("plural")
    return plural["one"]["stringUnit"]["value"] if plural and "one" in plural else None


def placeholders(text):
    # "%2$@" is "%@" put in another place.
    return sorted(re.sub(r"\d+\$", "", p) for p in PLACEHOLDER.findall(text) if p != "%%")


def texts(localization):
    if "stringUnit" in localization:
        return [localization["stringUnit"]["value"]]
    return [form["stringUnit"]["value"] for form in localization.get("variations", {}).get("plural", {}).values()]


def export(language, folder, size):
    catalog = load()
    todo = []
    for key in live(catalog):
        entry = catalog["strings"][key]
        if language in entry.get("localizations", {}):
            continue
        item = {"key": key}
        one = english_one(entry)
        if one:
            item["one"] = one
        todo.append(item)
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    for index in range(0, len(todo), size):
        name = folder / f"{language}-{index // size + 1:02d}.json"
        name.write_text(json.dumps(todo[index:index + size], ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"{language}: {len(todo)} keys in {-(-len(todo) // size)} files")


def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}


def bring_in(language, files):
    catalog = load()
    strings = catalog["strings"]
    done = 0
    problems = []
    for name in files:
        data = json.loads(Path(name).read_text(encoding="utf-8"))
        if isinstance(data, list):
            data = {item["key"]: item["translation"] for item in data}
        for key, value in data.items():
            if key not in strings:
                problems.append(f"{name}: not a key: {key[:70]}")
                continue
            forms = list(value.values()) if isinstance(value, dict) else [value]
            if any(not isinstance(f, str) or not f.strip() for f in forms):
                problems.append(f"{name}: empty translation: {key[:70]}")
                continue
            wrong = [f for f in forms if placeholders(f) != placeholders(key)]
            # A form for exactly one may leave the number out ("Every day").
            if wrong and not (isinstance(value, dict) and all(set(placeholders(f)) <= set(placeholders(key)) for f in wrong)):
                problems.append(f"{name}: placeholders differ: {key[:70]} -> {wrong[0][:70]}")
                continue
            if isinstance(value, dict):
                if "other" not in value:
                    problems.append(f"{name}: no 'other' form: {key[:70]}")
                    continue
                localization = {"variations": {"plural": {form: unit(text) for form, text in value.items()}}}
            else:
                localization = unit(value)
            strings[key].setdefault("localizations", {})[language] = localization
            done += 1
    save(catalog)
    print(f"{language}: {done} translations put in")
    for problem in problems:
        print("  " + problem)
    return 1 if problems else 0


def check():
    catalog = load()
    keys = live(catalog)
    bad = 0
    for language in LANGUAGES:
        missing, wrong = [], []
        for key in keys:
            localization = catalog["strings"][key].get("localizations", {}).get(language)
            if not localization:
                missing.append(key)
            elif any(not set(placeholders(t)) <= set(placeholders(key)) for t in texts(localization)):
                wrong.append(key)
        print(f"{language}: {len(keys) - len(missing)} of {len(keys)} translated, {len(wrong)} with wrong placeholders")
        for key in wrong[:10]:
            print("  wrong: " + key[:90])
        bad += len(missing) + len(wrong)
    return 1 if bad else 0


if __name__ == "__main__":
    args = sys.argv[1:]
    if len(args) >= 3 and args[0] == "export":
        size = int(args[args.index("--size") + 1]) if "--size" in args else 250
        export(args[1], args[2], size)
    elif len(args) >= 3 and args[0] == "import":
        sys.exit(bring_in(args[1], args[2:]))
    elif args == ["check"]:
        sys.exit(check())
    else:
        print(__doc__)
        sys.exit(2)
