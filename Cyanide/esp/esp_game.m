#import "esp_game.h"
#import "esp_kernel.h"
#import "../kexploit/krw.h"
#import "../LogTextView.h"
#import <string.h>
#import <math.h>
#import <stdio.h>
#import <time.h>

#define ESP_GENG_GLOBAL 0x111ce8c50ULL
#define ESP_MAX_ACTORS 1024

typedef struct {
    uint64_t a;
    uint64_t cls;
    uint64_t root;
    uint64_t ps;
    uint64_t cm;
    int cm_checked;
    int pc_checked;
    char name[48];
    uint64_t name_ps;
    double name_time;
} ESPActor;

static ESPActor g_actors[ESP_MAX_ACTORS];
static int g_nactors = 0;
static uint64_t g_prev_world = 0, g_prev_pl = 0, g_prev_arr = 0;
static int g_prev_num = -1;
static double g_last_scan = 0;
static int g_pc_checked = 0;
static uint64_t g_pc = 0, g_pawn = 0, g_pawn_cls = 0, g_cam = 0;
static int g_screenW = 844, g_screenH = 390;
static int g_pitch_down = 1;
static int g_fov_vertical = 0;

static double esp_now(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

void esp_game_reset(void)
{
    g_nactors = 0;
    g_prev_world = g_prev_pl = g_prev_arr = 0;
    g_prev_num = -1;
    g_last_scan = 0;
    g_pc_checked = 0;
    g_pc = g_pawn = g_pawn_cls = g_cam = 0;
}

void esp_game_set_screen(int w, int h)
{
    if (w > 0 && h > 0) { g_screenW = w; g_screenH = h; }
}

void esp_game_set_w2s(int pitch_down, int fov_vertical)
{
    g_pitch_down = pitch_down ? 1 : 0;
    g_fov_vertical = fov_vertical ? 1 : 0;
}

static ESPActor *esp_find_actor(uint64_t a)
{
    for (int i = 0; i < g_nactors; i++) if (g_actors[i].a == a) return &g_actors[i];
    return NULL;
}

static int esp_actor_in_list(uint64_t a)
{
    return esp_find_actor(a) != NULL;
}

static void esp_read_name(ESPActor *ae)
{
    ae->name[0] = 0;
    if (!ae->ps) return;
    uint8_t raw[16];
    if (!esp_gread(ae->ps + 0x5d8ULL, raw, 16)) return;
    uint64_t sp = *(uint64_t *)(raw + 0);
    uint32_t ln = *(uint32_t *)(raw + 8);
    if (!sp || ln == 0 || ln > 40) return;
    uint8_t sb[96];
    size_t n = (size_t)ln * 2;
    if (n >= sizeof(sb)) n = sizeof(sb) - 1;
    if (!esp_gread(sp, sb, n)) return;
    int o = 0;
    for (size_t i = 0; i + 1 < n && o < (int)sizeof(ae->name) - 1; i += 2) {
        uint16_t c = (uint16_t)(sb[i] | (sb[i+1] << 8));
        if (c == 0) break;
        if (c < 0x20 || c > 0x7e) c = '?';
        ae->name[o++] = (char)c;
    }
    ae->name[o] = 0;
    ae->name_ps = ae->ps;
    ae->name_time = esp_now();
}

static void esp_scan_actors(uint64_t pl, double now)
{
    uint8_t hb[16];
    if (!esp_gread(pl + 0xa0ULL, hb, 16)) { g_nactors = 0; return; }
    uint64_t arr = *(uint64_t *)(hb + 0);
    int num = (int)*(uint32_t *)(hb + 8);
    if (!arr || num <= 0 || num > 3000) { g_nactors = 0; return; }
    if (num > ESP_MAX_ACTORS) num = ESP_MAX_ACTORS;
    // Keep existing entries; add new ones.
    uint64_t ptrs[ESP_MAX_ACTORS];
    if (!esp_gread(arr, ptrs, (size_t)num * 8)) { g_nactors = 0; return; }
    for (int i = 0; i < num; i++) {
        uint64_t a = ptrs[i];
        if (!a || a < 0x100000000ULL) continue;
        ESPActor *ae = esp_find_actor(a);
        if (!ae) {
            if (g_nactors >= ESP_MAX_ACTORS) continue;
            ae = &g_actors[g_nactors++];
            memset(ae, 0, sizeof(*ae));
            ae->a = a;
            ae->cls = esp_gread64(a + 0x10ULL);
        }
        if (!ae->cm_checked) {
            ae->cm = esp_gread64(a + 0x680ULL);
            ae->cm_checked = 1;
        }
    }
    g_last_scan = now;
}

static void esp_find_pc_and_pawn(void)
{
    if (!g_pc) {
        for (int i = 0; i < g_nactors; i++) {
            ESPActor *ae = &g_actors[i];
            if (g_actors[i].cm_checked && ae->cm && esp_actor_in_list(ae->cm)) {
                uint64_t back = esp_gread64(ae->cm + 0x5d0ULL);
                if (back == ae->a) {
                    g_pc = ae->a;
                    g_cam = ae->cm;
                    printf("[ESP] PC=%#llx CAM=%#llx\n", (unsigned long long)g_pc, (unsigned long long)g_cam);
                    break;
                }
            }
        }
    }
    if (g_pc && !g_pawn) {
        uint64_t pawn = esp_gread64(g_pc + 0x660ULL);
        if (pawn && pawn > 0x100000000ULL) {
            uint64_t pcam = esp_gread64(g_pc + 0x680ULL);
            if (pcam) g_cam = pcam;
            g_pawn = pawn;
            g_pawn_cls = esp_gread64(pawn + 0x10ULL);
            printf("[ESP] PAWN=%#llx class=%#llx\n", (unsigned long long)g_pawn, (unsigned long long)g_pawn_cls);
        }
    }
    if (g_pawn && !g_pawn_cls) {
        g_pawn_cls = esp_gread64(g_pawn + 0x10ULL);
    }
}

static int esp_w2s(float wx, float wy, float wz,
                   float camx, float camy, float camz,
                   float pitch_deg, float yaw_deg, float roll_deg, float fov_deg,
                   int W, int H, float *out_x, float *out_y, float *out_depth)
{
    (void)roll_deg;
    double dx = (double)wx - camx, dy = (double)wy - camy, dz = (double)wz - camz;
    double p = pitch_deg * M_PI / 180.0;
    double y = yaw_deg * M_PI / 180.0;
    double cp = cos(p), sp = sin(p), cy = cos(y), sy = sin(y);
    double zsign = g_pitch_down ? -1.0 : 1.0;
    double fx = cp * cy, fy = cp * sy, fz = zsign * sp;
    double rx = -sy, ry = cy, rz = 0.0;
    double ux = -zsign * sp * cy, uy = -zsign * sp * sy, uz = cp;
    double depth = dx * fx + dy * fy + dz * fz;
    if (depth <= 1.0) return 0;
    double right = dx * rx + dy * ry + dz * rz;
    double up = dx * ux + dy * uy + dz * uz;
    double f;
    if (g_fov_vertical) {
        f = ((double)H / 2.0) / tan((double)fov_deg * M_PI / 360.0);
    } else {
        f = ((double)W / 2.0) / tan((double)fov_deg * M_PI / 360.0);
    }
    double sx = (double)W / 2.0 + (right / depth) * f;
    double sy2 = (double)H / 2.0 - (up / depth) * f;
    if (out_x) *out_x = (float)sx;
    if (out_y) *out_y = (float)sy2;
    if (out_depth) *out_depth = (float)depth;
    return 1;
}

int esp_game_snapshot(ESPEntity *out, int cap, ESPSnapshot *snap)
{
    memset(snap, 0, sizeof(*snap));
    snap->screenW = g_screenW;
    snap->screenH = g_screenH;
    if (!esp_kernel_ready()) {
        if (!esp_kernel_attach()) { snprintf(snap->err, sizeof(snap->err), "no game attach"); return 0; }
    }
    double now = esp_now();
    uint64_t geng = esp_gread64(ESP_GENG_GLOBAL + esp_kernel_gslide());
    if (!geng) { snprintf(snap->err, sizeof(snap->err), "GEngine null"); return 0; }
    uint64_t wlp = esp_gread64(geng + 0xd50ULL);
    uint64_t e0 = wlp ? esp_gread64(wlp) : 0;
    uint64_t world = e0 ? esp_gread64(e0 + 0x290ULL) : 0;
    if (!world) { snprintf(snap->err, sizeof(snap->err), "world null"); return 0; }
    uint64_t pl = esp_gread64(world + 0xb8ULL);
    if (!pl) { snprintf(snap->err, sizeof(snap->err), "level null"); return 0; }
    if (world != g_prev_world || pl != g_prev_pl) {
        esp_game_reset();
        g_prev_world = world; g_prev_pl = pl;
    }
    // read actor array header to know if we need a rescan
    uint8_t hb[16];
    uint64_t arr = 0; int num = 0;
    if (esp_gread(pl + 0xa0ULL, hb, 16)) {
        arr = *(uint64_t *)(hb + 0);
        num = (int)*(uint32_t *)(hb + 8);
    }
    if (arr != g_prev_arr || num != g_prev_num || (now - g_last_scan) > 5.0) {
        if (arr != g_prev_arr) {
            // Array moved: drop cached actors.
            g_nactors = 0;
            g_pc = g_pawn = g_pawn_cls = g_cam = 0;
        }
        g_prev_arr = arr; g_prev_num = num;
        esp_scan_actors(pl, now);
    }
    esp_find_pc_and_pawn();
    snap->world = world; snap->pl = pl; snap->pc = g_pc; snap->pawn = g_pawn;
    snap->actorCount = g_nactors;
    if (!g_cam) { snprintf(snap->err, sizeof(snap->err), "no camera manager"); return 0; }
    uint8_t cb[0x40];
    if (!esp_gread(g_cam + 0x650ULL, cb, sizeof(cb))) {
        snprintf(snap->err, sizeof(snap->err), "cam pov unreadable");
        g_cam = 0; return 0;
    }
    memcpy(&snap->camx, cb + 0, 4);
    memcpy(&snap->camy, cb + 4, 4);
    memcpy(&snap->camz, cb + 8, 4);
    memcpy(&snap->pitch, cb + 0x18, 4);
    memcpy(&snap->yaw, cb + 0x1c, 4);
    memcpy(&snap->roll, cb + 0x20, 4);
    memcpy(&snap->fov, cb + 0x30, 4);
    if (!(snap->fov > 1.0f && snap->fov < 179.0f)) snap->fov = 80.0f;
    snap->valid = 1;
    // local pawn position
    if (g_pawn) {
        uint64_t root = esp_gread64(g_pawn + 0x260ULL);
        if (root) {
            uint8_t pb[12];
            if (esp_gread(root + 0x200ULL, pb, 12)) {
                memcpy(&snap->px, pb + 0, 4);
                memcpy(&snap->py, pb + 4, 4);
                memcpy(&snap->pz, pb + 8, 4);
            }
        }
    }
    int n = 0;
    int vis = 0;
    if (g_pawn_cls) {
        for (int i = 0; i < g_nactors && n < cap; i++) {
            ESPActor *ae = &g_actors[i];
            if (ae->cls != g_pawn_cls) continue;
            if (!ae->root) ae->root = esp_gread64(ae->a + 0x260ULL);
            if (!ae->ps) ae->ps = esp_gread64(ae->a + 0x5f0ULL);
            if (!ae->root) continue;
            uint8_t posb[12];
            if (!esp_gread(ae->root + 0x200ULL, posb, 12)) continue;
            float wx, wy, wz;
            memcpy(&wx, posb + 0, 4); memcpy(&wy, posb + 4, 4); memcpy(&wz, posb + 8, 4);
            if (!(wx == wx) || !(wy == wy) || !(wz == wz)) continue;
            if (fabsf(wx) < 1.0f && fabsf(wy) < 1.0f && fabsf(wz) < 1.0f) continue;
            ESPEntity *e = &out[n];
            memset(e, 0, sizeof(*e));
            e->actor = ae->a;
            e->wx = wx; e->wy = wy; e->wz = wz;
            e->is_self = (ae->a == g_pawn);
            float hp = 0, mhp = 0;
            uint8_t hpb[8];
            if (esp_gread(ae->a + 0x1060ULL, hpb, 8)) {
                memcpy(&hp, hpb + 0, 4); memcpy(&mhp, hpb + 4, 4);
            }
            if (hp < 0 || hp > 100000 || mhp < 0 || mhp > 100000) { hp = 0; mhp = 0; }
            e->hp = hp; e->maxhp = mhp;
            e->has_ps = ae->ps != 0;
            if (ae->ps && (ae->name_ps != ae->ps || strlen(ae->name) == 0 || (now - ae->name_time) > 10.0)) {
                esp_read_name(ae);
            }
            if (ae->name[0]) snprintf(e->name, sizeof(e->name), "%s", ae->name);
            else snprintf(e->name, sizeof(e->name), "%s", e->is_self ? "me" : "?");
            float dx = wx - snap->camx, dy = wy - snap->camy, dz = wz - snap->camz;
            e->dist = sqrtf(dx*dx + dy*dy + dz*dz) / 100.0f;
            float sx = 0, sy = 0, depth = 0;
            if (esp_w2s(wx, wy, wz, snap->camx, snap->camy, snap->camz,
                        snap->pitch, snap->yaw, snap->roll, snap->fov,
                        g_screenW, g_screenH, &sx, &sy, &depth)) {
                float hx = 0, hy = 0, hd = 0;
                if (esp_w2s(wx, wy, wz + 175.0f, snap->camx, snap->camy, snap->camz,
                            snap->pitch, snap->yaw, snap->roll, snap->fov,
                            g_screenW, g_screenH, &hx, &hy, &hd)) {
                    float bh = sy - hy;
                    if (bh < 8.0f) bh = 8.0f;
                    if (bh > 900.0f) bh = 900.0f;
                    e->box_h = bh;
                    e->box_w = bh * 0.55f;
                    e->box_x = sx - e->box_w / 2.0f;
                    e->box_y = hy;
                }
                e->sx = sx; e->sy = sy;
                if (sx > -50 && sx < g_screenW + 50 && sy > -50 && sy < g_screenH + 50 && depth > 30.0f) {
                    e->visible = 1;
                    vis++;
                }
            }
            n++;
        }
    }
    snap->charCount = n;
    snap->visibleCount = vis;
    return n;
}
