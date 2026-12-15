#!/usr/bin/env python3
"""Point resources/AltSource.json at a new release (7.3.217: the build workflow runs this).

usage: update_altsource.py <version> <published_at> <download_url> <size> [note]

Keeps one entry in `versions`, as CLAUDE.md asks, and sets the app's top fields
and both subtitles to the same release.
"""
import json
import sys
from pathlib import Path

PATH = Path(__file__).resolve().parent.parent / "resources" / "AltSource.json"


def main() -> None:
    version, date, url, size = sys.argv[1:5]
    note = sys.argv[5].strip() if len(sys.argv) > 5 else ""
    if not note:
        note = f"{version} 업데이트예요."
    source = json.loads(PATH.read_text(encoding="utf-8"))
    app = source["apps"][0]
    entry = {
        "version": version,
        "buildVersion": version.split(".")[-1],
        "date": date,
        "downloadURL": url,
        "size": int(size),
        "minOSVersion": "15.0",
        "localizedDescription": note,
    }
    app["versions"] = [entry]
    app["version"] = version
    app["versionDate"] = date
    app["versionDescription"] = note
    app["downloadURL"] = url
    app["size"] = int(size)
    subtitle = f"NeoFreeBird version {version}"
    source["subtitle"] = subtitle
    app["subtitle"] = subtitle
    PATH.write_text(json.dumps(source, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
