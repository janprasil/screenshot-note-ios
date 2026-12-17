#!/usr/bin/env python3
"""Checks the String Catalogs and the Swift sources (run in CI).

- Every catalog has English as source; every translatable key has `en` and `cs`.
- Keys used in code are semantic (`area.name`, lower camel case) and exist in the catalog; no catalog key is stale.
- No Czech text in Swift string literals in App (except App/Tests), Sources and Widgets; it belongs in the catalogs.
- Comments are in English: no Czech diacritics in Swift comments (all Swift sources) or `#` comments (scripts, YAML).
"""

import glob
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOGS = {"App/Resources/Localizable.xcstrings": ["App"], "Widgets/Localizable.xcstrings": ["Widgets", "App/Shared"]}
PLIST_CATALOG = "App/Resources/InfoPlist.xcstrings"
LANGUAGES = ("en", "cs")
SEMANTIC = re.compile(r"[a-z][A-Za-z0-9]*(\.[a-z0-9][A-Za-z0-9]*)+")
SPEC = re.compile(r"%(?:\d+\$)?(?:lld|ld|d|@|\.?\d*f)")
# Literals after these on the same line are symbol names or file names, not localization keys.
NOT_TEXT = re.compile(r"systemImage:|systemName:|\bas:|FileStore\.load\(")
CZECH = re.compile("[áčďéěíňóřšťúůýžÁČĎÉĚÍŇÓŘŠŤÚŮÝŽ„“]")


def literals(src):
    """Single-line string literals outside comments: (line, text with `\\(…)`, interpolation count, line text
    before it, (start, end))."""
    out, i, n = [], 0, len(src)

    def read(i):
        j, text, interps = i + 1, "", 0
        while src[j] != '"':
            if src.startswith("\\(", j):
                depth, k = 1, j + 2
                while depth:
                    if src[k] == '"':
                        k = read(k)[0]
                        continue
                    depth += {"(": 1, ")": -1}.get(src[k], 0)
                    k += 1
                text, interps, j = text + "\\(" + src[j + 2 : k - 1] + ")", interps + 1, k
            elif src[j] == "\\":
                text, j = text + src[j : j + 2], j + 2
            else:
                text, j = text + src[j], j + 1
        return j + 1, text, interps

    while i < n:
        if src.startswith("//", i):
            end = src.find("\n", i)
            i = n if end < 0 else end
        elif src.startswith("/*", i):
            i = src.index("*/", i) + 2
        elif src.startswith('"""', i):
            i = src.index('"""', i + 3) + 3
        elif src[i] == '"':
            end, text, interps = read(i)
            out.append((src.count("\n", 0, i) + 1, text, interps, src[src.rfind("\n", 0, i) + 1 : i], (i, end)))
            i = end
        else:
            i += 1
    return out


def strip_literals(src):
    """Swift source with every string literal replaced by `""`."""
    out, i = [], 0
    for *_, (start, end) in literals(src):
        out.append(src[i:start] + '""')
        i = end
    return "".join(out) + src[i:]


def has_language(entry, lang):
    loc = entry.get("localizations", {}).get(lang, {})
    return "stringUnit" in loc or "variations" in loc


def main():
    errors = []
    for path in list(CATALOGS) + [PLIST_CATALOG]:
        cat = json.loads((ROOT / path).read_text())
        if cat.get("sourceLanguage") != "en":
            errors.append(f"{path}: sourceLanguage must be en")
        for key, entry in cat["strings"].items():
            if entry.get("shouldTranslate") is False:
                continue
            for lang in LANGUAGES:
                if not has_language(entry, lang):
                    errors.append(f"{path}: {key!r} has no {lang}")

    # App/Tests holds expected texts in both languages on purpose.
    swift = sorted(
        p for d in ("App", "Sources", "Widgets") for p in (ROOT / d).rglob("*.swift") if "App/Tests" not in p.as_posix()
    )
    sources = {p: literals(p.read_text()) for p in swift}
    for path, dirs in CATALOGS.items():
        keys = {k for k, e in json.loads((ROOT / path).read_text())["strings"].items() if e.get("shouldTranslate") is not False}
        areas = {k.split(".")[0] for k in keys}
        # Catalog key: semantic name plus one format specifier per interpolation ("home.queue.summary %lld %lld").
        by_name = {}
        for k in keys:
            name, *rest = k.split(" ")
            if not SEMANTIC.fullmatch(name) or not all(SPEC.fullmatch(r) for r in rest):
                errors.append(f"{path}: key {k!r} is not semantic")
            by_name.setdefault(name, set()).add(len(rest))
        used = set()
        for file, lits in sources.items():
            rel = file.relative_to(ROOT).as_posix()
            if not any(rel.startswith(d + "/") for d in dirs):
                continue
            for line, text, interps, before, _ in lits:
                name = text.split(" ")[0]
                if not SEMANTIC.fullmatch(name) or name.split(".")[0] not in areas or NOT_TEXT.search(before):
                    continue
                used.add(name)
                # `String(localized:defaultValue:)` keys have no interpolations; `Text("key \(x)")` has one per specifier.
                counts = by_name.get(name)
                if counts is None or interps not in counts:
                    errors.append(f"{rel}:{line}: {text!r} is not in {path}")
        for name in sorted(set(by_name) - used):
            errors.append(f"{path}: {name!r} is not used in code")

    for file, lits in sources.items():
        for line, text, *_ in lits:
            if CZECH.search(text):
                errors.append(f"{file.relative_to(ROOT)}:{line}: Czech text belongs in a String Catalog: {text!r}")

    # Comments: what is left of a Swift file without its string literals, and `#` comments elsewhere.
    for file in sorted(p for d in ("App", "Sources", "Tests", "Widgets", "scripts") for p in (ROOT / d).rglob("*.swift")):
        src = file.read_text()
        for n, line in enumerate(strip_literals(src).split("\n"), 1):
            if CZECH.search(line):
                errors.append(f"{file.relative_to(ROOT)}:{n}: comments are in English: {line.strip()!r}")
    others = [ROOT / "project.yml", *ROOT.glob(".github/**/*.yml"), *ROOT.glob("scripts/*.sh"), *ROOT.glob("scripts/*.py")]
    for file in others:
        for n, line in enumerate(file.read_text().split("\n"), 1):
            comment = re.search(r"(?:^|\s)#(?!!)(.*)", line)
            if comment and CZECH.search(comment.group(1)) and file.name != Path(__file__).name:
                errors.append(f"{file.relative_to(ROOT)}:{n}: comments are in English: {line.strip()!r}")

    for e in errors:
        print(e, file=sys.stderr)
    if errors:
        sys.exit(1)
    print("localization OK")


if __name__ == "__main__":
    main()
