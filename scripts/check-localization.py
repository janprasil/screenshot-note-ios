#!/usr/bin/env python3
"""Checks the String Catalogs and the Swift sources (run in CI).

- Every catalog has English as source; every translatable key has `en` and `cs`.
- Keys used in code are semantic (`area.name`, lower camel case) and exist in the catalog; no catalog key is stale.
- No Czech text in Swift string literals in App (except App/Tests), Sources and Widgets; it belongs in the catalogs.
- UI text in App and Widgets is a key: a `defaultValue` matches the catalog's English text; a literal passed to a
  SwiftUI text API (`Text(`, `Button(` …) or any other literal with a space or a capital first letter fails unless
  the call says `// not localized: <why>`. This catches Czech without diacritics too. Not covered: a single
  lowercase word outside a SwiftUI text API, literals nested in an interpolation.
- `en` and `cs` of a key use the same format specifiers, in every plural form (keys with substitutions are skipped).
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
NOT_TEXT = re.compile(r"systemImage:|systemName:|\bas:|FileStore\.load\(|verbatim:")
CZECH = re.compile("[áčďéěíňóřšťúůýžÁČĎÉĚÍŇÓŘŠŤÚŮÝŽ„“]")


def literals(src):
    """String literals outside comments (multi-line ones as raw text): (line, text with `\\(…)`, interpolation count, line text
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
            end = src.index('"""', i + 3) + 3
            out.append((src.count("\n", 0, i) + 1, src[i + 3 : end - 3].strip(), 0, src[src.rfind("\n", 0, i) + 1 : i], (i, end)))
            i = end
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


# Literals in these calls are not UI text.
NOT_UI = re.compile(
    r"(?:NSPredicate\(format:|\.unexpected\(|\bprint\(|fatalError\(|\bassert(?:ionFailure)?\(|precondition(?:Failure)?\()\s*$"
)
# The first argument of these is shown to the user, so a literal there must be a key.
UI_CALL = re.compile(
    r"(?:\b(?:Text|Button|Label|Toggle|Section|Picker|LabeledContent|TextField|ProgressView|NavigationLink|Menu)"
    r"|\.(?:navigationTitle|accessibilityLabel|accessibilityHint|confirmationDialog|alert|help))\(\s*$"
)
TEXT_LIKE = re.compile(r"[A-Za-z]{2,}")
ESCAPES = {"n": "\n", "t": "\t", '"': '"', "\\": "\\", "'": "'", "0": "\0", "r": "\r"}


def plain(text):
    """Text as it reads, with interpolations and format specifiers as one marker, for comparing code and catalog."""
    out, i = "", 0
    while i < len(text):
        if text.startswith("\\(", i):
            depth, i = 1, i + 2
            while depth and i < len(text):
                depth += {"(": 1, ")": -1}.get(text[i], 0)
                i += 1
            out += "%"
        elif text[i] == "\\" and i + 1 < len(text):
            out, i = out + ESCAPES.get(text[i + 1], text[i + 1]), i + 2
        else:
            out, i = out + text[i], i + 1
    return SPEC.sub("%", out)


def forms(entry, lang):
    """Every `lang` string of a catalog entry (plain, or each plural form). None with substitutions."""
    loc = entry.get("localizations", {}).get(lang, {})
    if "substitutions" in loc:
        return None
    units = [loc["stringUnit"]] if "stringUnit" in loc else []
    units += [f["stringUnit"] for f in loc.get("variations", {}).get("plural", {}).values() if "stringUnit" in f]
    return [u.get("value", "") for u in units]


def value(entry, lang):
    """The `lang` string of a catalog entry; for plurals the `other` form. None with substitutions."""
    loc = entry.get("localizations", {}).get(lang, {})
    if "substitutions" in loc:
        return None
    unit = loc.get("stringUnit") or loc.get("variations", {}).get("plural", {}).get("other", {}).get("stringUnit")
    return unit and unit.get("value")


def specifiers(text):
    """Format specifier types, positions dropped (`%2$lld` is `%lld`)."""
    return sorted(re.sub(r"\d+\$", "", s) for s in SPEC.findall(text))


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
            # Every form uses the specifiers of the English text; a plural form may leave the count out.
            en, en_forms, cs_forms = value(entry, "en"), forms(entry, "en"), forms(entry, "cs")
            if en and en_forms is not None and cs_forms is not None:
                allowed = set(specifiers(en))
                if value(entry, "cs") and specifiers(value(entry, "cs")) != specifiers(en):
                    errors.append(f"{path}: {key!r} has other format specifiers in en and cs")
                elif any(not set(specifiers(f)) <= allowed for f in en_forms + cs_forms):
                    errors.append(f"{path}: {key!r} has a plural form with other format specifiers")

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

    # UI text: every literal that reads as text is a key or the key's English `defaultValue`.
    english = {
        path: {k.split(" ")[0]: value(e, "en") for k, e in json.loads((ROOT / path).read_text())["strings"].items()}
        for path in CATALOGS
    }
    for file, lits in sources.items():
        rel = file.relative_to(ROOT).as_posix()
        if not rel.startswith(("App/", "Widgets/")):
            continue
        # The catalog of the most specific folder wins (App/Shared belongs to the widget catalog).
        catalog = max(
            ((d, path) for path, dirs in CATALOGS.items() for d in dirs if rel.startswith(d + "/")),
            key=lambda c: len(c[0]),
        )[1]
        src, key, key_end = file.read_text(), None, 0
        lines = src.split("\n")
        for line, text, _, before, (start, end) in lits:
            lead = src[max(0, start - 80) : start].rstrip()
            if lead.endswith("localized:"):
                key, key_end = text, end
                continue
            if lead.endswith("defaultValue:"):
                # Only the key of the same call: no closing parenthesis in between.
                same_call = key is not None and ")" not in strip_literals(src[key_end:start])
                en = english[catalog].get(key) if same_call else None
                if en is not None and plain(text) != plain(en):
                    errors.append(f"{rel}:{line}: defaultValue differs from the English text of {key!r}: {text!r}")
                key = None
                continue
            marked = any("// not localized:" in l for l in lines[line - 1 : src.count("\n", 0, end) + 1])
            name = text.split(" ")[0]
            if SEMANTIC.fullmatch(name) or NOT_TEXT.search(before) or NOT_UI.search(lead) or marked:
                continue
            words = re.sub(r"%", "", plain(text))
            if TEXT_LIKE.search(words) and (
                UI_CALL.search(lead) or " " in words.strip() or re.match(r"[A-Z][a-z]", words)
            ):
                errors.append(f"{rel}:{line}: UI text must be a catalog key: {text!r}")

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
