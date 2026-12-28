#!/usr/bin/env python3
import os
import pathlib
import plistlib
import sys

app = pathlib.Path(sys.argv[1])
path = app / "commandDictionary.plist"
if not path.exists():
    # fall back to the mini resources copy if it was not flattened
    alt = app / "Resources_mini" / "commandDictionary.plist"
    if alt.exists():
        path = alt
    else:
        raise SystemExit(f"commandDictionary.plist not found in {app}")

with path.open("rb") as f:
    data = plistlib.load(f)

commands = {
    "krw": ["MAIN", "krw_main", "", "no"],
    "kread": ["MAIN", "kread_main", "", "no"],
    "kfind": ["MAIN", "kfind_main", "", "no"],
    "kdump": ["MAIN", "kdump_main", "", "no"],
    "kslide": ["MAIN", "kslide_main", "", "no"],
    "kbase": ["MAIN", "kbase_main", "", "no"],
}
for name, entry in commands.items():
    data[name] = entry

with path.open("wb") as f:
    plistlib.dump(data, f, fmt=plistlib.FMT_XML)
print(f"patch_plist: added {len(commands)} commands to {path}")
