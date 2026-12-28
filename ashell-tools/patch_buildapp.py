#!/usr/bin/env python3
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
lib = sys.argv[2]
t = path.read_text()
old = '''                "CODE_SIGNING_ALLOWED=NO",
                "build",'''
new = f'''                "CODE_SIGNING_ALLOWED=NO",
                "OTHER_LDFLAGS=-L Frameworks/ -Wl,-force_load,{lib} -lcompression -lz",
                "build",'''
if t.count(old) != 1:
    raise SystemExit(f"pattern count={t.count(old)} in {path}")
path.write_text(t.replace(old, new, 1))
print("patch_buildapp: ok")
