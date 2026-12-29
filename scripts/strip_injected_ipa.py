#!/usr/bin/env python3
"""Turns an already-patched X IPA back into a plain one.

7.3.230: X 12.53 was taken from NeoFreeBird's own release IPA
(NeoFreeBird-sideloaded-X_<ver>_<x>.ipa), the decrypted X with their build
injected. Building on it as is would inject our dylibs a second time. This
removes what their build added (the dylibs, CydiaSubstrate, BHTwitter.bundle,
cyan.entitlements) and the load commands for them in the Twitter binary.
An IPA without BHTwitter.dylib is left untouched.

    python3 scripts/strip_injected_ipa.py <ipa>
"""
import os
import shutil
import struct
import subprocess
import sys
import tempfile

INJECTED_FILES = [
    "Frameworks/BHTwitter.dylib",
    "Frameworks/CallessKit.dylib",
    "Frameworks/libbhFLEX.dylib",
    "Frameworks/zxPluginsInject.dylib",
    "Frameworks/CydiaSubstrate.framework",
    "BHTwitter.bundle",
    "cyan.entitlements",
]
INJECTED_LOADS = {
    "@rpath/BHTwitter.dylib",
    "@rpath/CallessKit.dylib",
    "@rpath/libbhFLEX.dylib",
    "@rpath/zxPluginsInject.dylib",
    "@rpath/CydiaSubstrate.framework/CydiaSubstrate",
    "@executable_path/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
}
DYLIB_CMDS = {0xC, 0x80000018, 0x8000001F, 0x23}  # LOAD, LOAD_WEAK, REEXPORT, LAZY_LOAD


def strip_loads(path, names=INJECTED_LOADS):
    data = bytearray(open(path, "rb").read())
    magic, _, _, _, ncmds, sizeofcmds = struct.unpack_from("<IiiIII", data, 0)
    if magic != 0xFEEDFACF:
        raise SystemExit(f"error: {path} is not a thin arm64 Mach-O")
    off = 32
    keep, removed = [], []
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, off)
        blob = bytes(data[off:off + size])
        off += size
        if cmd in DYLIB_CMDS:
            name_off = struct.unpack_from("<I", blob, 8)[0]
            name = blob[name_off:].split(b"\0")[0].decode()
            if name in names:
                removed.append(name)
                continue
        keep.append(blob)
    new = b"".join(keep)
    data[32:32 + sizeofcmds] = new + b"\0" * (sizeofcmds - len(new))
    struct.pack_into("<II", data, 16, len(keep), len(new))
    open(path, "wb").write(data)
    return removed


def main():
    ipa = os.path.abspath(sys.argv[1])
    tmp = tempfile.mkdtemp()
    try:
        subprocess.run(["unzip", "-q", ipa, "-d", tmp], check=True)
        app = os.path.join(tmp, "Payload", "Twitter.app")
        if not os.path.exists(os.path.join(app, "Frameworks", "BHTwitter.dylib")):
            print("plain X IPA, nothing to strip")
            return
        removed = strip_loads(os.path.join(app, "Twitter"))
        for rel in INJECTED_FILES:
            p = os.path.join(app, rel)
            if os.path.isdir(p):
                shutil.rmtree(p)
            elif os.path.exists(p):
                os.remove(p)
        print("removed load commands:", ", ".join(removed) or "none")
        os.remove(ipa)
        subprocess.run(["zip", "-qry", ipa, "Payload"], cwd=tmp, check=True)
        print("stripped", ipa)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
