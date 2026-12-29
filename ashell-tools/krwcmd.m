// krwcmd.m — a-Shell mini KRW commands for iPhone14,2 / iOS 27.2.1 (24B156)
// Commands: krw [local|online], kbase, kslide, kread, kfind, kdump
// The KRW session is initialized only by "krw" and is never torn down between commands.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CommonCrypto/CommonDigest.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdarg.h>
#include <errno.h>
#include <unistd.h>
#include <fcntl.h>
#include <ctype.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <dlfcn.h>

#include "krw.h"
#include "target_profile.h"

typedef FILE *(*KWIosStdoutFn)(void);

/* ---- output ------------------------------------------------------------ */

static FILE *KOut(void) {
    static KWIosStdoutFn fn = NULL;
    static int tried = 0;
    if (!tried) {
        tried = 1;
        fn = (KWIosStdoutFn)dlsym(RTLD_DEFAULT, "ios_stdout");
    }
    if (fn) {
        FILE *f = fn();
        if (f) return f;
    }
    return stdout;
}

static void KPrintf(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    FILE *f = KOut();
    vfprintf(f, fmt, ap);
    va_end(ap);
    fflush(f);
}

static void KCopyLastError(char *buf, size_t len) {
    NSString *e = krw_last_error();
    if (e.length) {
        snprintf(buf, len, "%s", e.UTF8String ?: "");
    } else {
        snprintf(buf, len, "(no error text)");
    }
}

/* ---- helpers ----------------------------------------------------------- */

static NSString *KWSysctl(NSString *name) {
    const char *cname = name.UTF8String;
    size_t size = 0;
    if (!cname || sysctlbyname(cname, NULL, &size, NULL, 0) != 0 || size < 2)
        return @"?";
    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (sysctlbyname(cname, data.mutableBytes, &size, NULL, 0) != 0)
        return @"?";
    NSString *s = [NSString stringWithUTF8String:data.bytes];
    return s.length ? s : @"?";
}

static NSString *KWProfileName(void) {
    NSString *machine = KWSysctl(@"hw.machine");
    NSString *build = KWSysctl(@"kern.osversion");
    const KRWTargetProfile *p = KRWTargetProfileFind(machine, build);
    if (p) return KRWTargetProfileName(p);
    return [NSString stringWithFormat:@"unsupported(%@/%@)", machine, build];
}

// 39-bit kernel VA: top 25 bits are all ones.
static int KIsKernelAddr(uint64_t a) {
    return a != 0 && (a >> 39) == 0x1FFFFFFULL;
}

static int KParseU64(const char *s, uint64_t *out) {
    if (!s || !*s || *s == '-' || *s == '+') return 0;
    errno = 0;
    char *end = NULL;
    unsigned long long v = strtoull(s, &end, 0);
    if (errno != 0 || end == s) return 0;
    while (*end && isspace((unsigned char)*end)) end++;
    if (*end != '\0') return 0;
    *out = (uint64_t)v;
    return 1;
}

static int KHexVal(int c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

/* Parse a hex byte string (optional 0x, spaces/colons/underscores ignored). */
static int KParseHex(const char *s, uint8_t **out, size_t *outLen) {
    if (!s || !*s) return 0;
    if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) s += 2;
    size_t cap = strlen(s) / 2 + 2;
    uint8_t *buf = malloc(cap);
    if (!buf) return 0;
    size_t n = 0;
    int hi = -1;
    for (; *s; s++) {
        unsigned char c = (unsigned char)*s;
        if (isspace(c) || c == ':' || c == ',' || c == '_') continue;
        int v = KHexVal(c);
        if (v < 0) { free(buf); return 0; }
        if (hi < 0) {
            hi = v;
        } else {
            if (n >= cap) { free(buf); return 0; }
            buf[n++] = (uint8_t)((hi << 4) | v);
            hi = -1;
        }
    }
    if (hi >= 0 || n == 0) { free(buf); return 0; }
    *out = buf;
    *outLen = n;
    return 1;
}

static int KEnsureKRW(void) {
    if (!krw_is_ready()) {
        KPrintf("ERROR: KRW not enabled. Run `krw` first.\n");
        return 0;
    }
    return 1;
}

/* Validate addr/len and compute end (exclusive). */
static int KCheckRange(uint64_t addr, uint64_t len, uint64_t *endOut,
                       const char *who) {
    if (len == 0) {
        KPrintf("ERROR: %s: len must be > 0\n", who);
        return 0;
    }
    uint64_t end = 0;
    if (__builtin_add_overflow(addr, len, &end)) {
        KPrintf("ERROR: %s: addr+len overflow (addr=0x%016llx len=0x%llx)\n",
                who, (unsigned long long)addr, (unsigned long long)len);
        return 0;
    }
    if (!KIsKernelAddr(addr) || !KIsKernelAddr(end - 1)) {
        KPrintf("ERROR: %s: range not canonical kernel address "
                "(addr=0x%016llx len=0x%llx end=0x%016llx)\n",
                who, (unsigned long long)addr, (unsigned long long)len,
                (unsigned long long)end);
        return 0;
    }
    *endOut = end;
    return 1;
}

/* ---- lifecycle cleanup ------------------------------------------------- */

static void KWCleanupKRW(const char *reason) {
    if (!krw_is_ready()) return;
    int status = krw_deinit();
    NSString *err = krw_last_error();
    NSLog(@"[a-Shell KRW] cleanup on %s: status=%d error=%@",
          reason, status, err.length ? err : @"(none)");
}

__attribute__((constructor)) static void KWInstallLifecycleCleanup(void) {
    @autoreleasepool {
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        NSOperationQueue *mainQueue = [NSOperationQueue mainQueue];
        [nc addObserverForName:UIApplicationDidEnterBackgroundNotification
                        object:nil
                         queue:mainQueue
                    usingBlock:^(__unused NSNotification *note) {
            KWCleanupKRW("background");
        }];
        [nc addObserverForName:UIApplicationWillTerminateNotification
                        object:nil
                         queue:mainQueue
                    usingBlock:^(__unused NSNotification *note) {
            KWCleanupKRW("terminate");
        }];
    }
}

/* ---- krw --------------------------------------------------------------- */

int krw_main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1 && (strcmp(argv[1], "off") == 0 ||
                         strcmp(argv[1], "disable") == 0)) {
            if (!krw_is_ready()) {
                KPrintf("krw: not enabled\n");
                return 0;
            }
            int status = krw_deinit();
            if (status != KRWStatusOK) {
                char err[256];
                KCopyLastError(err, sizeof err);
                KPrintf("ERROR: krw_deinit failed status=%d error=%s\n",
                        status, err);
                return 1;
            }
            KPrintf("krw: disabled (KRW session cleaned)\n");
            return 0;
        }
        int online = 0;
        if (argc > 1) {
            if (strcmp(argv[1], "online") == 0) online = 1;
            else if (strcmp(argv[1], "local") == 0) online = 0;
            else {
                KPrintf("usage: krw [local|online|off]\n"
                        "  local  - prefer Documents/kernelcache, then bundled kernelcache\n"
                        "  online - skip local kernelcache and download the exact build\n"
                        "  off    - clean up the KRW session now\n");
                return 1;
            }
        }
        if (krw_is_ready()) {
            KRWInfo info = krw_info();
            KPrintf("krw: already enabled profile=%s slide=0x%llx base=0x%016llx\n",
                    KWProfileName().UTF8String,
                    (unsigned long long)info.kernelSlide,
                    (unsigned long long)info.kernelBase);
            return 0;
        }
        NSString *profileName = KWProfileName();
        if ([profileName hasPrefix:@"unsupported"]) {
            KPrintf("ERROR: no KRW profile for this device: %s\n",
                    profileName.UTF8String);
            return 1;
        }
        KPrintf("krw: profile=%s mode=%s\n", profileName.UTF8String,
                online ? "online" : "local");
        if (online) setenv("KRW_FORCE_ONLINE", "1", 1);
        else unsetenv("KRW_FORCE_ONLINE");
        krw_log_block_t logger = ^(NSString *line) {
            KPrintf("%s\n", line.UTF8String ?: "");
        };
        int status = krw_init(logger);
        unsetenv("KRW_FORCE_ONLINE");
        if (status != KRWStatusOK) {
            char err[512];
            KCopyLastError(err, sizeof err);
            KPrintf("ERROR: krw_init failed status=%d error=%s\n", status, err);
            return 1;
        }
        KRWInfo info = krw_info();
        KPrintf("krw enabled profile=%s slide=0x%llx base=0x%016llx\n",
                profileName.UTF8String,
                (unsigned long long)info.kernelSlide,
                (unsigned long long)info.kernelBase);
        return 0;
    }
}

/* ---- kbase ------------------------------------------------------------- */

int kbase_main(int argc, char **argv) {
    (void)argc; (void)argv;
    @autoreleasepool {
        if (!KEnsureKRW()) return 1;
        KRWInfo info = krw_info();
        KPrintf("base=0x%016llx slide=0x%llx profile=%s\n",
                (unsigned long long)info.kernelBase,
                (unsigned long long)info.kernelSlide,
                KWProfileName().UTF8String);
        return 0;
    }
}

/* ---- kslide (+ device tree) ------------------------------------------- */

#define KW_DT_HEAD_OFF 0xfffffff007c6e6a8ULL
#define KW_DT_SIZE_OFF 0xfffffff007c6e6b8ULL

int kslide_main(int argc, char **argv) {
    (void)argc; (void)argv;
    @autoreleasepool {
        if (!KEnsureKRW()) return 1;
        KRWInfo info = krw_info();
        uint64_t slide = info.kernelSlide;
        KPrintf("slide=0x%llx base=0x%016llx\n",
                (unsigned long long)slide,
                (unsigned long long)info.kernelBase);

        uint64_t headAddr = KW_DT_HEAD_OFF + slide;
        uint64_t sizeAddr = KW_DT_SIZE_OFF + slide;
        uint64_t head = 0, size = 0;
        int failed = 0;
        int rc = krw_kreadbuf(headAddr, &head, sizeof(head));
        if (rc != KRWStatusOK) {
            char err[256];
            KCopyLastError(err, sizeof err);
            KPrintf("ERROR: kslide DT head read failed addr=0x%016llx "
                    "status=%d error=%s\n",
                    (unsigned long long)headAddr, rc, err);
            failed = 1;
        }
        rc = krw_kreadbuf(sizeAddr, &size, sizeof(size));
        if (rc != KRWStatusOK) {
            char err[256];
            KCopyLastError(err, sizeof err);
            KPrintf("ERROR: kslide DT size read failed addr=0x%016llx "
                    "status=%d error=%s\n",
                    (unsigned long long)sizeAddr, rc, err);
            failed = 1;
        }
        if (failed) return 1;
        KPrintf("DT=0x%016llx size=0x%llx\n",
                (unsigned long long)head, (unsigned long long)size);
        return 0;
    }
}

/* ---- kread ------------------------------------------------------------- */

int kread_main(int argc, char **argv) {
    @autoreleasepool {
        if (!KEnsureKRW()) return 1;
        if (argc < 2) {
            KPrintf("usage: kread <addr> [len]  (len default 0x40, max 0x400; 0x prefix supported)\n");
            return 1;
        }
        uint64_t addr = 0, len = 0x40, end = 0;
        if (!KParseU64(argv[1], &addr)) {
            KPrintf("ERROR: kread: bad address '%s'\n", argv[1]);
            return 1;
        }
        if (argc >= 3 && !KParseU64(argv[2], &len)) {
            KPrintf("ERROR: kread: bad length '%s'\n", argv[2]);
            return 1;
        }
        if (len > 0x400) {
            KPrintf("ERROR: kread len 0x%llx exceeds 0x400; use kdump/kfind\n",
                    (unsigned long long)len);
            return 1;
        }
        if (!KCheckRange(addr, len, &end, "kread")) return 1;

        uint8_t buf[0x400];
        int rc = krw_kreadbuf(addr, buf, (size_t)len);
        if (rc != KRWStatusOK) {
            char err[256];
            KCopyLastError(err, sizeof err);
            KPrintf("ERROR: kread failed addr=0x%016llx len=0x%llx "
                    "status=%d error=%s\n",
                    (unsigned long long)addr, (unsigned long long)len, rc, err);
            return 1;
        }
        FILE *f = KOut();
        for (uint64_t off = 0; off < len; off += 16) {
            size_t n = (size_t)((len - off) > 16 ? 16 : (len - off));
            fprintf(f, "0x%016llx:", (unsigned long long)(addr + off));
            for (size_t i = 0; i < n; i++) fprintf(f, " %02x", buf[off + i]);
            fputc('\n', f);
        }
        fflush(f);
        return 0;
    }
}

/* ---- kfind ------------------------------------------------------------- */

#define KF_CHUNK 0x1000UL
#define KF_CTX   32UL

int kfind_main(int argc, char **argv) {
    @autoreleasepool {
        if (!KEnsureKRW()) return 1;
        if (argc < 4) {
            KPrintf("usage: kfind <addr> <len> <hexpattern>  (pattern is hex, 0x optional)\n");
            return 1;
        }
        uint64_t addr = 0, len = 0, end = 0;
        if (!KParseU64(argv[1], &addr) || !KParseU64(argv[2], &len)) {
            KPrintf("ERROR: kfind: bad addr or len\n");
            return 1;
        }
        uint8_t *pat = NULL;
        size_t plen = 0;
        if (!KParseHex(argv[3], &pat, &plen)) {
            KPrintf("ERROR: kfind: bad hex pattern '%s'\n", argv[3]);
            return 1;
        }
        if (!KCheckRange(addr, len, &end, "kfind")) { free(pat); return 1; }

        size_t maxBuf = KF_CTX + KF_CHUNK + plen - 1 + KF_CTX;
        uint8_t *rbuf = malloc(maxBuf);
        if (!rbuf) {
            KPrintf("ERROR: kfind: out of memory\n");
            free(pat);
            return 1;
        }
        uint64_t cur = addr;
        unsigned long hits = 0;
        while (cur < end) {
            size_t prim = (size_t)((end - cur) > KF_CHUNK ? KF_CHUNK : (end - cur));
            uint64_t rstart = ((cur - addr) >= KF_CTX) ? (cur - KF_CTX) : addr;
            uint64_t primEnd = cur + prim;
            uint64_t after = (uint64_t)plen - 1 + KF_CTX;
            uint64_t rend = ((end - primEnd) <= after) ? end : (primEnd + after);
            size_t rlen = (size_t)(rend - rstart);
            if (rlen > maxBuf) rlen = maxBuf; // defensive; should not happen

            int rc = krw_kreadbuf(rstart, rbuf, rlen);
            if (rc != KRWStatusOK) {
                char err[256];
                KCopyLastError(err, sizeof err);
                KPrintf("ERROR: kfind read failed at 0x%016llx "
                        "(window 0x%016llx+0x%zx) status=%d error=%s\n",
                        (unsigned long long)cur,
                        (unsigned long long)rstart, rlen, rc, err);
                free(rbuf);
                free(pat);
                return 1;
            }
            size_t searchStart = (size_t)(cur - rstart);
            for (size_t i = searchStart; i < searchStart + prim; i++) {
                if (i + plen > rlen) break;
                if (memcmp(rbuf + i, pat, plen) != 0) continue;
                uint64_t abs = rstart + (uint64_t)i;
                hits++;
                uint64_t hitEnd = abs + plen;
                uint64_t ctxStart = ((abs - addr) >= KF_CTX) ? abs - KF_CTX : addr;
                uint64_t ctxEnd = ((end - hitEnd) >= KF_CTX) ? hitEnd + KF_CTX : end;
                if (ctxStart < rstart) ctxStart = rstart;
                if (ctxEnd > rend) ctxEnd = rend;
                size_t coff = (size_t)(ctxStart - rstart);
                size_t clen = (size_t)(ctxEnd - ctxStart);
                KPrintf("HIT 0x%016llx\n", (unsigned long long)abs);
                FILE *f = KOut();
                fprintf(f, "  hex:");
                for (size_t k = 0; k < clen; k++) {
                    fprintf(f, " %02x", rbuf[coff + k]);
                }
                fputc('\n', f);
                fprintf(f, "  ascii: ");
                for (size_t k = 0; k < clen; k++) {
                    unsigned char c = rbuf[coff + k];
                    fputc((c >= 0x20 && c < 0x7f) ? c : '.', f);
                }
                fputc('\n', f);
                fflush(f);
            }
            cur = primEnd;
        }
        free(rbuf);
        free(pat);
        if (hits == 0) {
            KPrintf("kfind: no match\n");
            return 1;
        }
        KPrintf("kfind: %lu hit(s)\n", hits);
        return 0;
    }
}

/* ---- kdump ------------------------------------------------------------- */

int kdump_main(int argc, char **argv) {
    @autoreleasepool {
        if (!KEnsureKRW()) return 1;
        if (argc < 3) {
            KPrintf("usage: kdump <addr> <len> [path]\n"
                    "  default path: Documents/KRW/dump-<addr>-<len>.bin\n");
            return 1;
        }
        uint64_t addr = 0, len = 0, end = 0;
        if (!KParseU64(argv[1], &addr) || !KParseU64(argv[2], &len)) {
            KPrintf("ERROR: kdump: bad addr or len\n");
            return 1;
        }
        if (!KCheckRange(addr, len, &end, "kdump")) return 1;

        NSString *docs = NSSearchPathForDirectoriesInDomains(
            NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        if (docs.length == 0) {
            KPrintf("ERROR: kdump: Documents directory unavailable\n");
            return 1;
        }
        NSString *rel;
        if (argc >= 4 && argv[3][0]) {
            rel = [NSString stringWithUTF8String:argv[3]];
        } else {
            rel = [NSString stringWithFormat:@"KRW/dump-0x%llx-0x%llx.bin",
                   (unsigned long long)addr, (unsigned long long)len];
        }
        NSString *path = rel.isAbsolutePath ? rel
            : [docs stringByAppendingPathComponent:rel];
        NSString *dir = path.stringByDeletingLastPathComponent;
        NSError *dirErr = nil;
        if (![[NSFileManager defaultManager]
                createDirectoryAtPath:dir
                withIntermediateDirectories:YES
                attributes:nil
                error:&dirErr]) {
            KPrintf("ERROR: kdump: cannot create %s: %s\n",
                    dir.UTF8String,
                    dirErr.localizedDescription.UTF8String ?: "unknown");
            return 1;
        }
        FILE *f = fopen(path.fileSystemRepresentation, "wb");
        if (!f) {
            KPrintf("ERROR: kdump: cannot create %s: %s\n",
                    path.UTF8String, strerror(errno));
            return 1;
        }
        uint8_t *buf = malloc(0x1000);
        if (!buf) {
            KPrintf("ERROR: kdump: out of memory\n");
            fclose(f);
            unlink(path.fileSystemRepresentation);
            return 1;
        }
        CC_SHA256_CTX ctx;
        CC_SHA256_Init(&ctx);
        uint64_t off = 0;
        int failed = 0;
        while (off < len) {
            size_t want = (size_t)((len - off) > 0x1000 ? 0x1000 : (len - off));
            int rc = krw_kreadbuf(addr + off, buf, want);
            if (rc != KRWStatusOK) {
                char err[256];
                KCopyLastError(err, sizeof err);
                KPrintf("ERROR: kdump read failed addr=0x%016llx chunk=0x%zx "
                        "status=%d error=%s\n",
                        (unsigned long long)(addr + off), want, rc, err);
                failed = 1;
                break;
            }
            if (fwrite(buf, 1, want, f) != want) {
                KPrintf("ERROR: kdump write failed at 0x%016llx: %s\n",
                        (unsigned long long)(addr + off), strerror(errno));
                failed = 1;
                break;
            }
            CC_SHA256_Update(&ctx, buf, (CC_LONG)want);
            off += want;
        }
        free(buf);
        if (failed) {
            fclose(f);
            unlink(path.fileSystemRepresentation);
            return 1;
        }
        if (fclose(f) != 0) {
            KPrintf("ERROR: kdump close failed: %s\n", strerror(errno));
            unlink(path.fileSystemRepresentation);
            return 1;
        }
        unsigned char digest[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256_Final(digest, &ctx);
        char hex[CC_SHA256_DIGEST_LENGTH * 2 + 1];
        for (size_t i = 0; i < CC_SHA256_DIGEST_LENGTH; i++)
            snprintf(hex + i * 2, 3, "%02x", digest[i]);
        KPrintf("wrote %llu bytes sha256=%s path=%s\n",
                (unsigned long long)off, hex, path.UTF8String);
        return 0;
    }
}
