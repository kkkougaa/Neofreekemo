#!/usr/bin/env python3
"""Merge the App Intents metadata of NFBShortcuts.framework into the app's own.

iOS lists the actions in <app>/Metadata.appintents only. X ships one already, so our
actions are added to it and X's are kept.

    python3 scripts/merge_app_intents.py <path to Twitter.app>
"""
import json
import os
import shutil
import sys


def merge(base, extra):
    for key, value in extra.items():
        mine = base.get(key)
        if isinstance(value, dict) and key != "generator":
            mine = base.setdefault(key, {})
            clash = set(mine) & set(value)
            if clash:
                sys.exit(f"error: App Intents metadata clash in {key}: {sorted(clash)}")
            mine.update(value)
        elif isinstance(value, list):
            base[key] = (mine or []) + value
        else:
            base.setdefault(key, value)
    return base


def main(app):
    ours = os.path.join(app, "Frameworks/NFBShortcuts.framework/Metadata.appintents")
    target = os.path.join(app, "Metadata.appintents")
    name = "extract.actionsdata"
    with open(os.path.join(ours, name), encoding="utf-8") as f:
        extra = json.load(f)
    if not extra.get("actions"):
        sys.exit("error: NFBShortcuts.framework has no actions in its metadata")
    for label, folder in (("ours", ours), ("X", target)):
        path = os.path.join(folder, "version.json")
        if os.path.exists(path):
            print(f"{label} metadata version:", " ".join(open(path).read().split()))
    if not os.path.isdir(target):
        shutil.copytree(ours, target)
        merged = extra
    else:
        path = os.path.join(target, name)
        with open(path, encoding="utf-8") as f:
            merged = merge(json.load(f), extra)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(merged, f, ensure_ascii=False, separators=(",", ":"))
    print("actions:", ", ".join(sorted(merged["actions"])))
    print("ours:", json.dumps(extra, ensure_ascii=False))


if __name__ == "__main__":
    main(sys.argv[1])
