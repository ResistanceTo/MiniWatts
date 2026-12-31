#!/usr/bin/env python3
"""Compares the string catalogs with the strings the compiler found in the source.

    scripts/check-strings.py [derived data folder]

Run it after ./scripts/build-ipa.sh, whose derived data it reads by default. xcodebuild
does not sync a catalog, only Xcode's own builds do, so a string that never reached one
passes every build and shows up in English on a Chinese phone. That is how the whole of
Raw data went untranslated for several releases.

Fails on a string that is used and has no entry, on one that has no zh-Hans translation
and is not marked as not translatable, and on an entry nothing uses.

It has to be the device build: the simulator leaves out the pairing code and its strings.
"""

import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LANGUAGE = "zh-Hans"
CATALOGS = {
    "MiniWatts": ROOT / "MiniWatts/Localizable.xcstrings",
    "WidgetExtension": ROOT / "Widget/Localizable.xcstrings",
}


def used_keys(derived_data, target):
    """The keys of the default table, from the .stringsdata the compiler left behind."""
    folders = list(derived_data.glob(
        f"Build/Intermediates.noindex/MiniWatts.build/Release-iphoneos/{target}.build/Objects-normal/arm64"))
    if not folders:
        sys.exit(f"check-strings: no Release device build of {target} under {derived_data}")
    # Derived data that has seen other branches keeps the output of files that are gone.
    sources = {path.stem for folder in ("Core", "MiniWatts", "Shared", "Widget")
               for path in (ROOT / folder).rglob("*.swift")}
    keys = set()
    for path in folders[0].glob("*.stringsdata"):
        if path.stem not in sources:
            continue
        for entry in json.loads(path.read_text()).get("tables", {}).get("Localizable", []):
            keys.add(entry["key"])
    return keys


def is_translated(entry):
    if entry.get("shouldTranslate") is False:
        return True
    localization = entry.get("localizations", {}).get(LANGUAGE, {})
    return bool(localization.get("stringUnit", {}).get("value") or localization.get("variations")
                or localization.get("substitutions"))


def main():
    derived_data = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "build/DerivedData"
    problems = 0
    for target, path in CATALOGS.items():
        entries = json.loads(path.read_text())["strings"]
        used = used_keys(derived_data, target)
        findings = {
            "used but missing from the catalog": used - entries.keys(),
            f"without a {LANGUAGE} translation": {k for k in used & entries.keys() if not is_translated(entries[k])},
            # A shortcut's parameter summary is looked up under keys like "Get ${metric}", which
            # App Intents makes itself and the compiler does not list.
            "in the catalog but unused": {k for k in entries.keys() - used if "${" not in k},
        }
        print(f"{target}: {len(used)} strings used, {len(entries)} in the catalog")
        for what, keys in findings.items():
            for key in sorted(keys):
                problems += 1
                print(f"  {what}: {key!r}")
    if problems:
        sys.exit(f"check-strings: {problems} problem(s)")


if __name__ == "__main__":
    main()
