#!/usr/bin/env python3
"""Fails if GradaUI shows text without looking it up in its own string catalog.

SwiftUI looks a literal up in the app's catalog unless told otherwise, and a miss shows English without any error. So
every literal with words in it must be inside `Text(…, bundle: .module)` or `String(localized: …, bundle: .module)`,
or be something nobody reads: a symbol name, an identifier, or one of NOT_TEXT.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCES = ROOT / "Packages/GradaKit/Sources/GradaUI"

# These look a literal up in the main bundle, wherever it is written.
BANNED = re.compile(r"\b(LocalizedStringKey|LocalizedStringResource|LocalizationValue|NSLocalizedString)\b"
                    r"|AttributedString\(localized:|\.localizedString\(forKey:")
# Arguments and calls that take a name, not text.
NAME_LABELS = {"systemImage", "systemName", "icon", "symbol", "verbatim", "separator", "string", "forResource",
               "withExtension", "forInfoDictionaryKey", "filenameExtension"}
# Map pins (`Annotation`) have no translations.
NAME_CALLS = {".accessibilityIdentifier", "Image", "#Preview", "Annotation"}
# Product names, a settings key and language codes. Still checked when passed on their own to a call, as a title is.
NOT_TEXT = {"Apple Health", "Garmin", "COROS", "Polar", "Suunto", "AppleLanguages", "Base", "en"}


def literals(source):
    """Every string literal, including those inside interpolations, as (offset, text, enclosing brackets). A bracket
    is [offset, offset of its current argument, whether that is its first argument]."""
    found, brackets = [], []

    def string(i):
        i += 1
        while source[i] != '"':
            if source.startswith("\\(", i):
                i = code(i + 1, interpolation=True)
            else:
                i += 2 if source[i] == "\\" else 1
        return i + 1

    def code(i, interpolation=False):
        depth = len(brackets)
        while i < len(source):
            character = source[i]
            if source.startswith("//", i):
                end = source.find("\n", i)
                i = len(source) if end == -1 else end
                continue
            if character == '"':
                context, end = [list(bracket) for bracket in brackets], string(i)
                found.append((i, source[i:end], context))
                i = end
                continue
            if character in "([{":
                brackets.append([i, i + 1, True])
            elif character in ")]}":
                brackets.pop()
                if interpolation and len(brackets) == depth:
                    return i + 1
            elif character == "," and brackets:
                brackets[-1][1:] = [i + 1, False]
            i += 1
        return i

    code(0)
    return found


def callee(source, bracket):
    if source[bracket[0]] != "(":
        return ""
    return re.search(r"[.\w#]*$", source[max(0, bracket[0] - 80):bracket[0]])[0]


def closing(source, start, ends):
    """The end of the bracket that opens at `start`, skipping brackets inside literals."""
    depth, i = 0, start
    while True:
        if i in ends:
            i = ends[i]
            continue
        depth += (source[i] in "([{") - (source[i] in ")]}")
        i += 1
        if depth == 0:
            return i


def has_bundle(source, bracket, ends):
    call = source[bracket[0]:closing(source, bracket[0], ends)]
    # Not in quotes: an interpolation can hold a lookup of its own.
    return re.search(r"\bbundle: \.module\b", re.sub(r'"(\\.|[^"\\])*"', '""', call)) is not None


def is_fine(source, offset, text, brackets, ends):
    innermost = brackets[-1] if brackets else [0, 0, False]
    name = callee(source, innermost)
    argument = source[innermost[1]:offset].strip()
    # The whole first argument of a call, which is where titles and keys go.
    is_first = innermost[2] and argument == "" and name != "" and source[ends[offset]] in ",)"

    lookup = next((b for b in reversed(brackets) if callee(source, b) == "Text"
                   or callee(source, b).startswith("String") and source.startswith("localized:", b[0] + 1)), None)
    if lookup and has_bundle(source, lookup, ends):
        return True
    if argument == "localized:" or is_first and name == "Text":
        return False

    words = re.sub(r"\\\(.*\)", "", text).strip('"')
    if not re.search(r"[A-Za-z]{2}", re.sub(r"\\u\{\w+\}", "", words)):
        # A pattern such as "\(title): \(summary)" is translated too.
        return not (is_first and "\\(" in text and not name.endswith(".contains"))
    if text.strip('"') in NOT_TEXT and not is_first or re.fullmatch(r"[a-z\d]+(\.[a-z\d]+)+", words):
        return True
    label = re.match(r"(\w+):", argument)
    return bool(label and label[1] in NAME_LABELS
                or name in NAME_CALLS
                # A chart's data and series names, which are never shown.
                or name == ".value" and not innermost[2]
                or re.search(r"\blet series = [^\n]*$", source[:offset]))


def check(path):
    # Text in the simulator's test tools is English only.
    source = re.sub(r"^#if DEBUG.*?^#endif", lambda block: "\n" * block[0].count("\n"), path.read_text("utf-8"),
                    flags=re.S | re.M)
    found = literals(source)
    ends = {offset: offset + len(text) for offset, text, _ in found}
    offsets = [offset for offset, text, brackets in found if not is_fine(source, offset, text, brackets, ends)]
    code = re.sub(r"//.*", lambda comment: " " * len(comment[0]), source)
    offsets += [match.start() for match in BANNED.finditer(code)]
    return sorted({source.count("\n", 0, offset) for offset in offsets}), source.split("\n")


failed = False
for path in sorted(SOURCES.rglob("*.swift")):
    numbers, lines = check(path)
    for number in numbers:
        print(f"{path.relative_to(ROOT)}:{number + 1}: {lines[number].strip()}")
        failed = True
sys.exit(failed)
