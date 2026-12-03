#!/usr/bin/env python3
"""Diff two Objective-C class dump files.

Input format (output of docs/objc_class_dump.py)::

    @class ClassName : SuperName
      ivar ivarName TypeEncoding
      prop propName Attributes
      + classMethod: TypeEncoding
      - instanceMethod: TypeEncoding
    @category ClassName (CategoryName)
      + ...
      - ...

Usage:
    python3 docs/class_dump_diff.py OLD.txt NEW.txt [--json] [--strict]

Exit codes:
    0 -- success (with --strict: no differences)
    1 -- with --strict only: differences were found
    2 -- file not found / unreadable / bad arguments

Standard library only. The parser is tolerant: blank lines and
unrecognised lines are ignored.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

_CLASS_RE = re.compile(r"^@class\s+(?P<name>\S+)(?:\s*:\s*(?P<super>\S+))?\s*$")
_CATEGORY_RE = re.compile(
    r"^@category\s+(?P<name>\S+)\s*\((?P<category>[^)]*)\)\s*$"
)


def _empty_entry(superclass=None):
    return {
        "superclass": superclass,
        "ivars": {},
        "properties": {},
        "methods": {},
    }


def parse_dump(text):
    """Parse class-dump *text* into a dict.

    Returns::

        {
          "classes": {
            "ClassName": {
              "superclass": "SuperName" | None,
              "ivars": {"ivarName": "TypeEncoding", ...},
              "properties": {"propName": "Attributes", ...},
              "methods": {"+method:": "TypeEncoding",
                          "-method:": "TypeEncoding", ...},
            }, ...
          },
          "categories": {
            "ClassName(CategoryName)": {
              "class": "ClassName",
              "category": "CategoryName",
              "superclass": None,
              "ivars": {...},
              "properties": {...},
              "methods": {...},
            }, ...
          },
        }

    Blank lines and unrecognised lines are ignored.
    """
    classes = {}
    categories = {}
    current = None  # dict entry currently receiving members

    for raw_line in text.splitlines():
        if not raw_line.strip():
            continue

        # Top-level lines are not indented.
        if not raw_line[0].isspace():
            m = _CLASS_RE.match(raw_line.strip())
            if m:
                entry = _empty_entry(superclass=m.group("super"))
                classes[m.group("name")] = entry
                current = entry
                continue
            m = _CATEGORY_RE.match(raw_line.strip())
            if m:
                key = f"{m.group('name')}({m.group('category')})"
                entry = _empty_entry(superclass=None)
                entry["class"] = m.group("name")
                entry["category"] = m.group("category")
                categories[key] = entry
                current = entry
                continue
            # Unknown top-level line: ignore, and stop attributing
            # following members to the previous entry only if it is
            # clearly a new section -- tolerant choice: keep ignoring.
            continue

        # Member lines.
        if current is None:
            continue
        line = raw_line.strip()
        parts = line.split()
        if not parts:
            continue
        kind = parts[0]
        if kind == "ivar" and len(parts) >= 3:
            # Type encoding is the remainder after the name (no spaces
            # in practice, but join to be tolerant).
            current["ivars"][parts[1]] = " ".join(parts[2:])
        elif kind == "prop" and len(parts) >= 3:
            current["properties"][parts[1]] = " ".join(parts[2:])
        elif kind in ("+", "-") and len(parts) >= 3:
            key = f"{kind}{parts[1]}"
            current["methods"][key] = " ".join(parts[2:])
        else:
            # Unknown member line: ignore.
            continue

    return {"classes": classes, "categories": categories}


def _diff_members(old_map, new_map):
    """Diff two name->value maps."""
    old_keys = set(old_map)
    new_keys = set(new_map)
    added = {k: new_map[k] for k in sorted(new_keys - old_keys)}
    removed = {k: old_map[k] for k in sorted(old_keys - new_keys)}
    changed = {
        k: {"old": old_map[k], "new": new_map[k]}
        for k in sorted(old_keys & new_keys)
        if old_map[k] != new_map[k]
    }
    return added, removed, changed


def _diff_entry(old_entry, new_entry, include_superclass=True):
    """Diff a single class/category entry; return None if unchanged."""
    change = {}

    if include_superclass:
        if old_entry.get("superclass") != new_entry.get("superclass"):
            change["superclass_change"] = {
                "old": old_entry.get("superclass"),
                "new": new_entry.get("superclass"),
            }
        else:
            change["superclass_change"] = None
    else:
        change["superclass_change"] = None

    for field, prefix in (
        ("ivars", "ivars"),
        ("properties", "properties"),
        ("methods", "methods"),
    ):
        added, removed, changed = _diff_members(
            old_entry.get(field, {}), new_entry.get(field, {})
        )
        change[f"added_{prefix}"] = added
        change[f"removed_{prefix}"] = removed
        change[f"changed_{prefix}"] = changed

    has = (
        change["superclass_change"] is not None
        or change["added_ivars"]
        or change["removed_ivars"]
        or change["changed_ivars"]
        or change["added_properties"]
        or change["removed_properties"]
        or change["changed_properties"]
        or change["added_methods"]
        or change["removed_methods"]
        or change["changed_methods"]
    )
    return change if has else None


def _diff_section(old_section, new_section, include_superclass=True):
    added = sorted(set(new_section) - set(old_section))
    removed = sorted(set(old_section) - set(new_section))
    changed = {}
    for name in sorted(set(old_section) & set(new_section)):
        c = _diff_entry(
            old_section[name], new_section[name],
            include_superclass=include_superclass,
        )
        if c is not None:
            changed[name] = c
    return added, removed, changed


def diff_dumps(old, new):
    """Diff two parsed dumps (as returned by :func:`parse_dump`).

    Returns a JSON-serialisable dict with added/removed/changed
    classes and categories plus a ``summary`` of counts and a
    boolean ``has_changes``.
    """
    added_classes, removed_classes, changed_classes = _diff_section(
        old.get("classes", {}), new.get("classes", {}),
        include_superclass=True,
    )
    added_categories, removed_categories, changed_categories = _diff_section(
        old.get("categories", {}), new.get("categories", {}),
        include_superclass=False,
    )

    # Count individual member changes for the summary.
    def _member_counts(changed_section):
        counts = 0
        for c in changed_section.values():
            if c.get("superclass_change") is not None:
                counts += 1
            for key in (
                "added_ivars", "removed_ivars", "changed_ivars",
                "added_properties", "removed_properties",
                "changed_properties", "added_methods", "removed_methods",
                "changed_methods",
            ):
                counts += len(c.get(key, {}))
        return counts

    member_changes = _member_counts(changed_classes) + _member_counts(
        changed_categories
    )
    total = (
        len(added_classes) + len(removed_classes) + len(changed_classes)
        + len(added_categories) + len(removed_categories)
        + len(changed_categories)
    )
    summary = {
        "added_classes": len(added_classes),
        "removed_classes": len(removed_classes),
        "changed_classes": len(changed_classes),
        "added_categories": len(added_categories),
        "removed_categories": len(removed_categories),
        "changed_categories": len(changed_categories),
        "member_changes": member_changes,
        "total_changes": total + member_changes,
    }
    return {
        "added_classes": added_classes,
        "removed_classes": removed_classes,
        "changed_classes": changed_classes,
        "added_categories": added_categories,
        "removed_categories": removed_categories,
        "changed_categories": changed_categories,
        "summary": summary,
        "has_changes": total > 0,
    }


def _format_entry_changes(out, name, change, indent="  "):
    out.append(f"{indent}{name}:")
    sc = change.get("superclass_change")
    if sc is not None:
        out.append(f"{indent}  superclass: {sc['old']} -> {sc['new']}")
    for label, added_k, removed_k, changed_k in (
        ("ivar", "added_ivars", "removed_ivars", "changed_ivars"),
        ("prop", "added_properties", "removed_properties",
         "changed_properties"),
        ("method", "added_methods", "removed_methods", "changed_methods"),
    ):
        for k, v in change[added_k].items():
            out.append(f"{indent}  + {label} {k} {v}")
        for k, v in change[removed_k].items():
            out.append(f"{indent}  - {label} {k} {v}")
        for k, v in change[changed_k].items():
            out.append(
                f"{indent}  ~ {label} {k}: {v['old']} -> {v['new']}"
            )


def format_text_report(diff):
    """Render *diff* (from :func:`diff_dumps`) as a text report."""
    out = []
    out.append("Class Dump Diff")
    out.append("===============")
    out.append("")

    out.append("Added Classes:")
    if diff["added_classes"]:
        out.extend(f"  + {n}" for n in diff["added_classes"])
    else:
        out.append("  (none)")
    out.append("")

    out.append("Removed Classes:")
    if diff["removed_classes"]:
        out.extend(f"  - {n}" for n in diff["removed_classes"])
    else:
        out.append("  (none)")
    out.append("")

    out.append("Changed Classes:")
    if diff["changed_classes"]:
        for name in sorted(diff["changed_classes"]):
            _format_entry_changes(out, name, diff["changed_classes"][name])
    else:
        out.append("  (none)")
    out.append("")

    out.append("Added Categories:")
    if diff["added_categories"]:
        out.extend(f"  + {n}" for n in diff["added_categories"])
    else:
        out.append("  (none)")
    out.append("")

    out.append("Removed Categories:")
    if diff["removed_categories"]:
        out.extend(f"  - {n}" for n in diff["removed_categories"])
    else:
        out.append("  (none)")
    out.append("")

    out.append("Changed Categories:")
    if diff["changed_categories"]:
        for name in sorted(diff["changed_categories"]):
            _format_entry_changes(
                out, name, diff["changed_categories"][name]
            )
    else:
        out.append("  (none)")
    out.append("")

    s = diff["summary"]
    out.append("Summary:")
    out.append(f"  added_classes: {s['added_classes']}")
    out.append(f"  removed_classes: {s['removed_classes']}")
    out.append(f"  changed_classes: {s['changed_classes']}")
    out.append(f"  added_categories: {s['added_categories']}")
    out.append(f"  removed_categories: {s['removed_categories']}")
    out.append(f"  changed_categories: {s['changed_categories']}")
    out.append(f"  member_changes: {s['member_changes']}")
    out.append(f"  total_changes: {s['total_changes']}")
    return "\n".join(out) + "\n"


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Diff two Objective-C class dump files."
    )
    parser.add_argument("old", help="old class dump file")
    parser.add_argument("new", help="new class dump file")
    parser.add_argument(
        "--json", action="store_true",
        help="output machine-readable JSON instead of text",
    )
    parser.add_argument(
        "--strict", action="store_true",
        help="exit 1 if there are differences, 0 otherwise",
    )
    args = parser.parse_args(argv)

    try:
        old_text = Path(args.old).read_text(encoding="utf-8")
        new_text = Path(args.new).read_text(encoding="utf-8")
    except OSError as exc:
        print(f"error: cannot read file: {exc}", file=sys.stderr)
        return 2

    try:
        diff = diff_dumps(parse_dump(old_text), parse_dump(new_text))
    except Exception as exc:  # parse failure -> exit 2
        print(f"error: cannot parse dump: {exc}", file=sys.stderr)
        return 2

    if args.json:
        print(json.dumps(diff, indent=2, sort_keys=True))
    else:
        print(format_text_report(diff), end="")

    if args.strict and diff["has_changes"]:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
