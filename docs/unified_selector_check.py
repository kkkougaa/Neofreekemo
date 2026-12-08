#!/usr/bin/env python3
"""Check that what the unified A/B mode reaches in X still exists in a new X.

Reads the hooks under src/Hooks (Unified*.x by default) and an Objective-C
class dump of the X build (output of docs/objc_class_dump.py, one or more
files: the main binary and its frameworks), then lists:

  * hooked classes that are not in the dump,
  * hooked methods that the hooked class (or a superclass in the dump) lacks,
  * classes named in objc_getClass("...") that are not in the dump,
  * selectors named in NSSelectorFromString(@"...") / @selector(...) and
    getter names (Getter(x, @"name")) that no class in the dump has,
  * ivars named in class_getInstanceVariable(..., "_name") that no class has.

Usage:
    python3 docs/unified_selector_check.py DUMP.txt [DUMP2.txt ...]
        [--sources 'src/Hooks/Unified*.x'] [--strict]

Exit codes: 0 ok (or differences without --strict), 1 differences with
--strict, 2 bad arguments or unreadable files. Standard library only.
"""

from __future__ import annotations

import argparse
import glob
import re
import sys
from dataclasses import dataclass, field

# Selectors every NSObject (or UIKit view/controller) answers; never reported.
FOUNDATION = {
    "init", "copy", "class", "description", "count", "length", "allObjects", "allKeys", "view", "window",
    "superview", "subviews", "layoutSubviews", "frame", "bounds", "text", "dealloc", "isHidden",
    "setHidden:", "alpha", "setAlpha:", "tag", "objectAtIndex:", "firstObject", "lastObject",
}


@dataclass
class ClassInfo:
    name: str
    superclass: str | None = None
    methods: set = field(default_factory=set)
    ivars: set = field(default_factory=set)


def parse_dump(paths):
    classes: dict[str, ClassInfo] = {}
    current = None
    for path in paths:
        with open(path, encoding="utf-8", errors="replace") as handle:
            for raw in handle:
                line = raw.rstrip("\n")
                match = re.match(r"@class\s+(\S+)(?:\s*:\s*(\S+))?", line)
                if match:
                    current = classes.setdefault(match.group(1), ClassInfo(match.group(1)))
                    current.superclass = match.group(2) or current.superclass
                    continue
                match = re.match(r"@category\s+(\S+)", line)
                if match:
                    current = classes.setdefault(match.group(1), ClassInfo(match.group(1)))
                    continue
                if current is None:
                    continue
                stripped = line.strip()
                match = re.match(r"[+-]\s*(\S+)", stripped)
                if match:
                    current.methods.add(match.group(1))
                    continue
                match = re.match(r"prop\s+(\S+)", stripped)
                if match:
                    name = match.group(1)
                    current.methods.add(name)
                    current.methods.add("set" + name[:1].upper() + name[1:] + ":")
                    continue
                match = re.match(r"ivar\s+(\S+)", stripped)
                if match:
                    current.ivars.add(match.group(1))
    return classes


def class_has(classes, name, selector):
    """True: found. None: not in X's classes, but a system superclass may have it. False: not there."""
    seen = set()
    while name and name in classes and name not in seen:
        seen.add(name)
        if selector in classes[name].methods:
            return True
        name = classes[name].superclass
    return None if name is not None and name not in classes else False


HOOK_METHOD = re.compile(r"^\s*[-+]\s*\([^)]*\)\s*(.+?)\s*\{?\s*$")


def method_selector(signature):
    parts = re.findall(r"(\w+)\s*:", signature)
    if parts:
        return "".join(p + ":" for p in parts)
    return signature.split()[0].strip("{ ;")


def scan_sources(patterns):
    hooks: dict[str, set] = {}
    named_classes: set = set()
    selectors: set = set()
    ivars: set = set()
    for pattern in patterns:
        for path in sorted(glob.glob(pattern)):
            current = None
            with open(path, encoding="utf-8", errors="replace") as handle:
                for line in handle:
                    match = re.match(r"^\s*%hook\s+(\S+)", line)
                    if match:
                        current = match.group(1)
                        hooks.setdefault(current, set())
                        continue
                    if re.match(r"^\s*%end\b", line):
                        current = None
                        continue
                    if current and not line.lstrip().startswith("%new"):
                        match = HOOK_METHOD.match(line)
                        if match and "%new" not in line:
                            hooks[current].add(method_selector(match.group(1)))
                    named_classes.update(re.findall(r'objc_getClass\("([^"]+)"\)', line))
                    named_classes.update(re.findall(r'NSClassFromString\(@"([^"]+)"\)', line))
                    selectors.update(re.findall(r'NSSelectorFromString\(@"([^"]+)"\)', line))
                    selectors.update(re.findall(r"@selector\(([^)]+)\)", line))
                    selectors.update(re.findall(r'Getter\([^,]+,\s*@"([^"]+)"\)', line))
                    ivars.update(re.findall(r'class_getInstanceVariable\([^,]+,\s*"([^"]+)"\)', line))
    return hooks, named_classes, selectors, ivars


def strip_new_methods(patterns, hooks):
    # %new methods are ours; drop them (the line after %new).
    for pattern in patterns:
        for path in sorted(glob.glob(pattern)):
            current = None
            pending_new = False
            with open(path, encoding="utf-8", errors="replace") as handle:
                for line in handle:
                    match = re.match(r"^\s*%hook\s+(\S+)", line)
                    if match:
                        current = match.group(1)
                        continue
                    if re.match(r"^\s*%end\b", line):
                        current = None
                        continue
                    if line.strip().startswith("%new"):
                        pending_new = True
                        continue
                    if pending_new and current:
                        match = HOOK_METHOD.match(line)
                        if match:
                            hooks.get(current, set()).discard(method_selector(match.group(1)))
                            pending_new = False


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("dumps", nargs="+")
    parser.add_argument("--sources", action="append", default=None)
    parser.add_argument("--strict", action="store_true")
    args = parser.parse_args(argv)
    patterns = args.sources or ["src/Hooks/Unified*.x"]
    try:
        classes = parse_dump(args.dumps)
    except OSError as error:
        print(f"cannot read dump: {error}", file=sys.stderr)
        return 2
    if not classes:
        print("the dump has no classes", file=sys.stderr)
        return 2
    hooks, named, selectors, ivars = scan_sources(patterns)
    strip_new_methods(patterns, hooks)
    all_methods = set()
    all_ivars = set()
    for info in classes.values():
        all_methods |= info.methods
        all_ivars |= info.ivars

    problems = []
    for cls in sorted(hooks):
        if cls not in classes:
            problems.append(f"hooked class missing: {cls}")
            continue
        for selector in sorted(hooks[cls]):
            found = class_has(classes, cls, selector)
            if found is False:
                problems.append(f"hooked method missing: -[{cls} {selector}]")
            elif found is None and selector not in FOUNDATION:
                problems.append(f"hooked method not in X's classes (fine if UIKit has it): -[{cls} {selector}]")
    for cls in sorted(named):
        if cls not in classes:
            problems.append(f"class missing: {cls}")
    for selector in sorted(selectors):
        if selector in FOUNDATION or selector in all_methods:
            continue
        problems.append(f"selector in no X class (fine if UIKit's or ours): {selector}")
    for ivar in sorted(ivars):
        if ivar not in all_ivars:
            problems.append(f"ivar in no class: {ivar}")

    for line in problems:
        print(line)
    print(f"{len(problems)} problem(s); {len(hooks)} hooked classes, {len(named)} named classes, "
          f"{len(selectors)} selectors, {len(ivars)} ivars checked against {len(classes)} classes")
    return 1 if problems and args.strict else 0


if __name__ == "__main__":
    sys.exit(main())
