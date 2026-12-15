#!/usr/bin/env python3
"""Check the two aligned APKs before loading the signing key."""
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from zipfile import ZipFile


def check(apk, expected):
    manifest = ET.fromstring(subprocess.check_output(
        ["apkanalyzer", "manifest", "print", str(apk)]))
    android = "{http://schemas.android.com/apk/res/android}"
    if (manifest.get("package") != expected or
            manifest.get(android + "sharedUserId") != "com.termux" or
            int(manifest.get(android + "sharedUserMaxSdkVersion", "999")) < 37):
        raise SystemExit(f"{apk}: unexpected package or shared UID for API 37")

    with ZipFile(apk) as archive, tempfile.TemporaryDirectory() as tmp:
        libraries = [n for n in archive.namelist()
                     if n.startswith("lib/") and n.endswith(".so")]
        if not libraries:
            raise SystemExit(f"{apk}: no native libraries")
        lib = Path(tmp) / "library.so"
        checked = 0
        for name in libraries:
            data = archive.read(name)
            # Emacs packages rcs2log as a .so so Android extracts the script.
            if (expected == "org.gnu.emacs" and name == "lib/arm64-v8a/librcs2log.so"
                    and data.startswith(b"#! /system/bin/sh\n")):
                continue
            if not data.startswith(b"\x7fELF"):
                raise SystemExit(f"{apk}: unexpected non-ELF file {name}")
            lib.write_bytes(data)
            report = subprocess.check_output(
                ["readelf", "-Whl", str(lib)], text=True)
            loads = [int(line.split()[-1], 0) for line in report.splitlines()
                     if line.lstrip().startswith("LOAD ")]
            if (not name.startswith("lib/arm64-v8a/") or "AArch64" not in report
                    or not loads or min(loads) < 16384):
                raise SystemExit(f"{apk}: check ARM64 and 16 KiB LOAD alignment for {name}")
            checked += 1
        if not checked:
            raise SystemExit(f"{apk}: no native binaries")
        print(f"{expected}: checked {checked} native libraries")


if __name__ == "__main__":
    directory = Path(sys.argv[1])
    for pattern, package in [("emacs-*.apk", "org.gnu.emacs"),
                             ("termux-app_*.apk", "com.termux")]:
        matches = list(directory.glob(pattern))
        if len(matches) != 1:
            raise SystemExit(f"Expected one {pattern}, got {len(matches)}")
        check(matches[0], package)
