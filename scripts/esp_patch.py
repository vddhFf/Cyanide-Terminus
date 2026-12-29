#!/usr/bin/env python3
"""Build-time patch: hook the auto-starting ESP module into Cyanide's
lifecycle so KRW is not detached when the app enters the background."""
import pathlib, sys

p = pathlib.Path('Cyanide/SettingsViewController.m')
s = p.read_text()

if '#import "esp/esp_controller.h"' not in s:
    anchor = '#import "SettingsViewController.h"\n'
    if anchor not in s:
        print('[esp_patch] import anchor missing'); sys.exit(1)
    s = s.replace(anchor, anchor + '#import "esp/esp_controller.h"\n', 1)

anchor2 = 'BOOL settings_krw_idle_detach_allowed(void)\n{\n'
if 'if (esp_is_running()) return NO;' not in s:
    if anchor2 not in s:
        print('[esp_patch] detach anchor missing'); sys.exit(1)
    s = s.replace(anchor2, anchor2 + '    if (esp_is_running()) return NO;\n', 1)

assert '#import "esp/esp_controller.h"' in s
assert 'if (esp_is_running()) return NO;' in s
p.write_text(s)
print('[esp_patch] SettingsViewController.m patched')
