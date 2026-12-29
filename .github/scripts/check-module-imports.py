#!/usr/bin/env python3
"""Fails if a GradaKit target or the widgets import a module that isn't on their list.

The compiler accepts any system framework, and another package target once an earlier build has left its module behind.
README.md's "Module layout" shows the same lists, so change both together.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
PACKAGE = ROOT / "Packages/GradaKit/Sources"
WIDGETS = ROOT / "GradaWidgets"

ALLOWED = {
    "GradaDomain": {"Foundation"},
    "GradaData": {"GradaDomain", "Foundation", "HealthKit", "SwiftData", "CoreData", "CoreLocation", "CryptoKit",
                  "Security", "Combine", "Observation", "os"},
    "GradaPresentation": {"GradaDomain", "Foundation", "Observation", "UserNotifications", "os"},
    "GradaDesign": {"GradaDomain", "SwiftUI", "UIKit"},
    "GradaUI": {"GradaDesign", "GradaPresentation", "GradaDomain", "SwiftUI", "Charts", "MapKit", "Combine",
                "UniformTypeIdentifiers", "UserNotifications", "WebKit"},
    "GradaWidgets": {"GradaDesign", "GradaDomain", "SwiftUI", "WidgetKit", "AppIntents"},
}

# `import Module`, `@testable public import Module`, `import struct Module.Name`, at the start of a line or after a `;`.
IMPORT = re.compile(r"(?:^|;)[^\S\n]*"
                    r"(?:@\w+(?:\([^)]*\))?\s*|(?:public|package|internal|fileprivate|private)\s+)*"
                    r"\b(import)\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?`?(\w+)", re.M)
# A `"""` opens a multi-line string only at the end of its line: `#"""#` is a string holding one quote.
STRING = re.compile(r'(#*)("""(?=[^\S\n]*\n)|")')


def without_comments_and_strings(source):
    """The source with both replaced by spaces, so that offsets and line numbers stay the same."""
    result = []

    def comment(i):
        if source[i + 1] == "/":
            end = source.find("\n", i)
            return len(source) if end < 0 else end
        depth = 0
        while i < len(source):
            if source.startswith("/*", i):
                depth, i = depth + 1, i + 2
            elif source.startswith("*/", i):
                depth, i = depth - 1, i + 2
                if depth == 0:
                    break
            else:
                i += 1
        return i

    def string(opening):
        hashes, quotes = opening.groups()
        i, escape = opening.end(), "\\" + hashes
        while i < len(source):
            if source.startswith(quotes + hashes, i):
                return i + len(quotes + hashes)
            if source.startswith(escape + "(", i):
                i = interpolation(i + len(escape) + 1)
            elif source.startswith(escape, i):
                i += len(escape) + 1
            elif source[i] == "\n" and quotes == '"':
                return i
            else:
                i += 1
        return i

    def skipped(i):
        """The end of the comment or string that starts at `i`, or `i` if none does."""
        if source.startswith(("//", "/*"), i):
            return comment(i)
        opening = STRING.match(source, i)
        return string(opening) if opening else i

    def interpolation(i):
        depth = 1
        while i < len(source) and depth:
            end = skipped(i)
            if end == i:
                depth += (source[i] == "(") - (source[i] == ")")
                end += 1
            i = end
        return i

    i = 0
    while i < len(source):
        end = skipped(i)
        if end == i:
            result.append(source[i])
            i += 1
        else:
            result.append(re.sub(r"[^\n]", " ", source[i:end]))
            i = end
    return "".join(result)


failed = False
for folder in sorted(path for path in PACKAGE.glob("*") if path.is_dir() and path.name not in ALLOWED):
    print(f"{folder.relative_to(ROOT)}: {folder.name} has no list of allowed imports")
    failed = True
for target, allowed in ALLOWED.items():
    folder = WIDGETS if target == WIDGETS.name else PACKAGE / target
    paths = sorted(folder.rglob("*.swift"))
    if not paths:
        print(f"{folder.relative_to(ROOT)}: no Swift files found")
        failed = True
    for path in paths:
        source = without_comments_and_strings(path.read_text("utf-8-sig"))
        for match in IMPORT.finditer(source):
            if match[2] not in allowed:
                line = source.count("\n", 0, match.start(1)) + 1
                print(f"{path.relative_to(ROOT)}:{line}: {target} may not import {match[2]}")
                failed = True
sys.exit(failed)
