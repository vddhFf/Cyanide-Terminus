#!/usr/bin/env python3
"""Link libkrwcmd.a into the a-Shell-mini app target only.

A global OTHER_LDFLAGS (command line or xcconfig) also reaches SwiftTerm's
macOS helper tool, which cannot link an iOS static library. Editing the
a-Shell-mini target's build configuration keeps the helper targets untouched.
"""
import re
import sys

path, lib = sys.argv[1], sys.argv[2]
t = open(path).read()

target_id = None
target_body = None
for m in re.finditer(
        r'([0-9A-F]{24}) /\* [^*]+ \*/ = \{\n\t\t\tisa = PBXNativeTarget;(.*?)\n\t\t\};',
        t, re.S):
    body = m.group(2)
    if 'name = "a-Shell-mini";' in body or 'name = a-Shell-mini;' in body:
        target_id = m.group(1)
        target_body = body
        break
if not target_id:
    raise SystemExit("a-Shell-mini target not found")

m = re.search(r'buildConfigurationList = ([0-9A-F]{24})', target_body)
if not m:
    raise SystemExit("buildConfigurationList not found")
list_id = m.group(1)

m = re.search(
    rf'{list_id} /\* [^*]+ \*/ = \{{\n\t\t\tisa = XCConfigurationList;(.*?)\n\t\t\}};',
    t, re.S)
if not m:
    raise SystemExit("XCConfigurationList block not found")
config_ids = re.findall(r'([0-9A-F]{24}) /\* (?:Debug|Release) \*/', m.group(1))
if not config_ids:
    raise SystemExit("no configurations found")

changed = 0
for cid in config_ids:
    cm = re.search(
        rf'({cid} /\* (?:Debug|Release) \*/ = \{{\n\t\t\tisa = XCBuildConfiguration;(.*?)\n\t\t\}};)',
        t, re.S)
    if not cm:
        continue
    block = cm.group(1)
    marker = 'OTHER_LDFLAGS = (\n'
    if marker not in block:
        # some configs may have a different formatting; skip rather than corrupt
        print(f"warning: OTHER_LDFLAGS array not found in {cid}")
        continue
    insert = (marker
              + '\t\t\t\t\t"-Wl,-force_load,%s",\n' % lib
              + '\t\t\t\t\t"-lcompression",\n')
    newblock = block.replace(marker, insert, 1)
    t = t.replace(block, newblock, 1)
    changed += 1

if changed == 0:
    raise SystemExit("failed to patch any a-Shell-mini configuration")
open(path, "w").write(t)
print(f"patch_project: linked {lib} into {changed} a-Shell-mini configuration(s)")
