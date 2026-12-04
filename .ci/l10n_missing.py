#!/usr/bin/env python3
"""Lists the strings a language is missing, compared with the most complete translation.

Usage: .ci/l10n_missing.py LANG        (e.g. fr, pt-BR, ko)
       .ci/l10n_missing.py LANG --stub  (also prints them as lines to paste and translate)

The keys are the English text. A string with no translation shows in English, so a partial
language is fine: nothing breaks.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent / "vita3k/ios/localization"
ENTRY = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";', re.M)


def keys(lang):
    path = ROOT / f"{lang}.lproj/Localizable.strings"
    return [m.group(1) for m in ENTRY.finditer(path.read_text(encoding="utf-8"))] if path.exists() else []


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    lang = sys.argv[1]
    languages = [p.name[:-6] for p in ROOT.glob("*.lproj") if p.name != "en.lproj"]
    reference = max(languages, key=lambda l: len(keys(l)))
    have = set(keys(lang))
    missing = [k for k in keys(reference) if k not in have]
    print(f"{lang}: {len(have)} strings, {len(missing)} missing (compared with {reference})", file=sys.stderr)
    for key in missing:
        print(f'"{key}" = "{key}";' if "--stub" in sys.argv else key)
    return 0


if __name__ == "__main__":
    sys.exit(main())
