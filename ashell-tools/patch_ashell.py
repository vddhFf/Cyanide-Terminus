#!/usr/bin/env python3
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1])


def patch(path, old, new):
    p = pathlib.Path(path)
    t = p.read_text()
    n = t.count(old)
    if n != 1:
        raise SystemExit(f"patch pattern count={n} in {p}: {old[:80]!r}")
    p.write_text(t.replace(old, new, 1))


# 1. Commands must run in the app host process (same process as python3 and KRW).
appd = root / "a-Shell/AppDelegate.swift"
old = ('commands += " help credits config call text play view z repeatCommand '
       'downloadFile downloadFolder photos ocr hideKeyboard hideToolbar '
       'showToolbar deactivate openurl"')
new = ('commands += " help credits config call text play view z repeatCommand '
       'downloadFile downloadFolder photos ocr hideKeyboard hideToolbar '
       'showToolbar deactivate openurl krw kread kfind kdump kslide kbase"')
patch(appd, old, new)

krw = root / "terminus/sources/krw/krw.m"

# 2. Local kernelcache: Documents first (user-provided), then bundled copy.
#    KRW_FORCE_ONLINE=1 bypasses both and uses the cached/downloaded image.
old_kc = """- (NSString *)bundledKernelcachePath {
    NSArray<NSString *> *names = @[
        [NSString stringWithFormat:@"kernelcache.%@",
            KRWTargetProfileName(_profile)],
        @"kernelcache",
    ];
    for (NSString *name in names) {
        NSString *path = [NSBundle.mainBundle pathForResource:name ofType:nil];
        if (path.length) return path;
    }
    return nil;
}"""
new_kc = """- (NSString *)bundledKernelcachePath {
    const char *forceOnline = getenv("KRW_FORCE_ONLINE");
    if (forceOnline && strcmp(forceOnline, "1") == 0) return nil;
    NSArray<NSString *> *names = @[
        [NSString stringWithFormat:@"kernelcache.%@",
            KRWTargetProfileName(_profile)],
        @"kernelcache",
    ];
    NSString *documents = [NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    for (NSString *name in names) {
        if (documents.length) {
            NSString *docPath = [documents stringByAppendingPathComponent:name];
            if ([[NSFileManager defaultManager] fileExistsAtPath:docPath])
                return docPath;
        }
        NSString *path = [NSBundle.mainBundle pathForResource:name ofType:nil];
        if (path.length) return path;
    }
    return nil;
}"""
patch(krw, old_kc, new_kc)

# 3. Online download: hw.target is hidden in the sandbox on some builds.
#    Fall back to the exact board config for iPhone14,2 / 24B156 (D63AP).
old_board = """    NSString *board = SysctlString("hw.target");
    if (!board.length) {
        [self emit:@"KASLR KERNELCACHE download unavailable: hw.target is hidden"];
        return NO;
    }"""
new_board = """    NSString *board = SysctlString("hw.target");
    if (!board.length || [board isEqualToString:@"?"]) {
        if ([machine isEqualToString:@"iPhone14,2"] &&
            [build isEqualToString:@"24B156"]) {
            board = @"d63ap";
        }
    }
    if (!board.length) {
        [self emit:@"KASLR KERNELCACHE download unavailable: hw.target is hidden"];
        return NO;
    }"""
patch(krw, old_board, new_board)

print("patch_ashell: ok")
