#import "esp_kernel.h"
#import "../kexploit/krw.h"
#import "../kexploit/kutils.h"
#import "../kexploit/kexploit_opa334.h"
#import "../kexploit/offsets.h"
#import "../LogTextView.h"
#import <string.h>
#import <stdio.h>

// Static kernel globals for the physical aperture table on 24B156.
#define ESP_APERT_COUNT_STATIC 0xfffffff007c6f678ULL
#define ESP_APERT_TABLE_STATIC 0xfffffff007c6f680ULL

typedef struct {
    uint64_t ps;
    uint64_t vs;
    uint64_t pc;
} ESPAperture;

static bool g_attached = false;
static uint64_t g_proc = 0, g_task = 0, g_vmap = 0, g_pmap = 0, g_gslide = 0;
static uint64_t g_rootVA = 0;
static int g_root_level = 1, g_max_level = 3;
static uint64_t g_shifts[4] = {0};
static ESPAperture g_ranges[32];
static int g_nranges = 0;

#define ESP_PG_CACHE 128
typedef struct { uint64_t va; uint64_t alias; } ESPPageCache;
static ESPPageCache g_pcache[ESP_PG_CACHE];
static int g_pcache_next = 0;

static inline uint64_t esp_ptr39(uint64_t raw)
{
    uint64_t v = raw & 0x7fffffffffULL;
    if (v & 0x4000000000ULL) v |= 0xffffffff80000000ULL;
    return v;
}

static uint64_t esp_map_phys(uint64_t pa)
{
    for (int i = 0; i < g_nranges; i++) {
        uint64_t start = g_ranges[i].ps;
        if (pa >= start && pa < start + g_ranges[i].pc * 0x4000ULL) {
            return g_ranges[i].vs + (pa - start);
        }
    }
    return 0;
}

static uint64_t esp_page_alias(uint64_t va)
{
    uint64_t pg = va & ~0x3fffULL;
    for (int i = 0; i < ESP_PG_CACHE; i++) {
        if (g_pcache[i].va == pg && g_pcache[i].alias) return g_pcache[i].alias;
    }
    uint64_t table = g_rootVA;
    uint64_t e = 0;
    bool ok = false;
    for (int lv = g_root_level; lv <= g_max_level; lv++) {
        uint64_t idx = (pg >> g_shifts[lv]) & 0x7ffULL;
        e = kread64(table + idx * 8ULL);
        if ((e & 3ULL) != 3ULL) { ok = false; break; }
        if (lv < g_max_level) {
            uint64_t next = esp_map_phys(e & 0x0000fffffffff000ULL);
            if (!next) { ok = false; break; }
            table = next;
        } else {
            ok = true;
        }
    }
    uint64_t alias = 0;
    if (ok) {
        uint64_t pa = e & 0x0000ffffffffc000ULL;
        alias = esp_map_phys(pa);
    }
    g_pcache[g_pcache_next].va = pg;
    g_pcache[g_pcache_next].alias = alias;
    g_pcache_next = (g_pcache_next + 1) % ESP_PG_CACHE;
    return alias;
}

bool esp_gread(uint64_t va, void *buf, size_t len)
{
    if (!g_attached) return false;
    uint8_t *out = (uint8_t *)buf;
    size_t done = 0;
    while (done < len) {
        uint64_t cur = va + done;
        uint64_t al = esp_page_alias(cur);
        if (!al) return false;
        uint64_t off = cur & 0x3fffULL;
        size_t chunk = len - done;
        if (chunk > 0x4000ULL - off) chunk = (size_t)(0x4000ULL - off);
        kreadbuf(al + off, out + done, chunk);
        done += chunk;
    }
    return true;
}

uint64_t esp_gread64(uint64_t va)
{
    uint64_t v = 0;
    if (!esp_gread(va, &v, sizeof(v))) return 0;
    return v;
}

bool esp_kernel_ready(void) { return g_attached; }
uint64_t esp_kernel_gslide(void) { return g_gslide; }

void esp_kernel_detach(void)
{
    g_attached = false;
    g_proc = g_task = g_vmap = g_pmap = g_gslide = g_rootVA = 0;
    memset(g_pcache, 0, sizeof(g_pcache));
}

bool esp_kernel_attach(void)
{
    if (g_attached) return true;
    uint64_t proc = proc_find_by_name("ShadowTrackerExt");
    if (!proc) {
        printf("[ESP] game process not found\n");
        return false;
    }
    uint64_t task = proc_task(proc);
    if (!task) { printf("[ESP] proc_task failed\n"); return false; }
    uint64_t vmap = task_get_vm_map(task);
    if (!vmap) { printf("[ESP] vm_map failed\n"); return false; }
    uint64_t pmap = esp_ptr39(kread64(vmap + 0x58ULL));
    if (!pmap) { printf("[ESP] pmap failed\n"); return false; }
    uint64_t rootVA = esp_ptr39(kread64(pmap));
    uint64_t attr = esp_ptr39(kread64(pmap + 0x20ULL));
    if (!rootVA || !attr) { printf("[ESP] pmap root/attr invalid\n"); return false; }
    uint8_t ab[0x70];
    kreadbuf(attr, ab, sizeof(ab));
    uint64_t lvlp = esp_ptr39(*(uint64_t *)(ab + 0));
    uint32_t rl = *(uint32_t *)(ab + 0x40);
    uint32_t ml = *(uint32_t *)(ab + 0x48);
    if (!lvlp || rl > 3 || ml > 3 || rl > ml) {
        printf("[ESP] pmap levels bad rl=%u ml=%u\n", rl, ml);
        return false;
    }
    uint64_t shifts[4] = {0};
    for (int lv = 0; lv < 4; lv++) {
        shifts[lv] = kread64(lvlp + (uint64_t)lv * 56ULL + 16ULL);
    }
    // Physical aperture ranges.
    int nr = 0;
    memset(g_ranges, 0, sizeof(g_ranges));
    if (g_kernel_slide) {
        uint64_t cntp = esp_ptr39(kread64(ESP_APERT_COUNT_STATIC + g_kernel_slide));
        uint64_t tbl = esp_ptr39(kread64(ESP_APERT_TABLE_STATIC + g_kernel_slide));
        uint64_t cnt = cntp ? kread64(cntp) : 0;
        if (tbl && cnt > 0 && cnt <= 32) {
            for (uint64_t i = 0; i < cnt; i++) {
                uint64_t e = tbl + 24ULL * i;
                g_ranges[nr].ps = kread64(e);
                g_ranges[nr].vs = esp_ptr39(kread64(e + 8));
                g_ranges[nr].pc = kread64(e + 16);
                if (g_ranges[nr].vs && g_ranges[nr].pc) nr++;
            }
        }
    }
    if (nr == 0) { printf("[ESP] aperture table empty slide=%#llx\n", (unsigned long long)g_kernel_slide); return false; }
    uint64_t mh = kread64(task + 0x618ULL);
    uint64_t gslide = (mh >= 0x100000000ULL) ? (mh - 0x100000000ULL) : 0;
    if (gslide < 0x100000ULL || gslide > 0x80000000ULL) {
        printf("[ESP] bad game slide mh=%#llx\n", (unsigned long long)mh);
        return false;
    }
    g_proc = proc; g_task = task; g_vmap = vmap; g_pmap = pmap;
    g_rootVA = rootVA; g_root_level = (int)rl; g_max_level = (int)ml;
    memcpy(g_shifts, shifts, sizeof(shifts));
    g_nranges = nr;
    g_gslide = gslide;
    memset(g_pcache, 0, sizeof(g_pcache));
    g_attached = true;
    printf("[ESP] attached pid=%u gslide=%#llx pmap=%#llx rl=%u ml=%u ranges=%d\n",
           kread32(proc + 0x60ULL), (unsigned long long)g_gslide,
           (unsigned long long)g_pmap, rl, ml, nr);
    return true;
}
