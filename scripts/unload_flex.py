#!/usr/bin/env python3
"""Keeps libbhFLEX.dylib in the app but takes its load command out of the X binary,
so it is not loaded at launch. src/Core/NFBFlex.m opens it when debug mode is on.

    python3 scripts/unload_flex.py <Payload/Twitter.app>
"""
import os
import sys

from strip_injected_ipa import strip_loads

LOAD = "@rpath/libbhFLEX.dylib"


def main():
    app = sys.argv[1]
    if not os.path.exists(os.path.join(app, "Frameworks", "libbhFLEX.dylib")):
        raise SystemExit("error: Frameworks/libbhFLEX.dylib is not in the app")
    if strip_loads(os.path.join(app, "Twitter"), {LOAD}) != [LOAD]:
        raise SystemExit(f"error: the X binary has no single load command for {LOAD}")
    print("libbhFLEX.dylib is loaded on demand only")


if __name__ == "__main__":
    main()
