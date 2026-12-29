#import "esp_overlay.h"
#import "../tweaks/remote_objc.h"
#import "../TaskRop/RemoteCall.h"
#import "../LogTextView.h"
#import <string.h>
#import <stdio.h>
#import <math.h>

#define ESP_POOL 64
#define ESP_BOX_TAG_BASE 90001

typedef struct { double x, y, w, h; } ESPRect;

static uint64_t g_win = 0;
static uint64_t g_boxes[ESP_POOL];
static uint64_t g_labels[ESP_POOL];
static char g_last_text[ESP_POOL][80];
static int g_last_vis[ESP_POOL];
static uint64_t g_status = 0;
static char g_last_status[160];
static int g_installed = 0;
static int g_level = 1;

static bool esp_send_double_main(uint64_t obj, const char *sel, double v)
{
    if (!r_is_objc_ptr(obj)) return false;
    r_msg2_main_raw(obj, sel, &v, sizeof(v), NULL, 0, NULL, 0, NULL, 0);
    return true;
}

static bool esp_send_rect_main(uint64_t obj, const char *sel, double x, double y, double w, double h)
{
    if (!r_is_objc_ptr(obj)) return false;
    ESPRect r = { x, y, w, h };
    r_msg2_main_raw(obj, sel, &r, sizeof(r), NULL, 0, NULL, 0, NULL, 0);
    return true;
}

static bool esp_send_rect_async(uint64_t obj, const char *sel, double x, double y, double w, double h)
{
    if (!r_is_objc_ptr(obj)) return false;
    ESPRect r = { x, y, w, h };
    return r_msg2_main_raw_async(obj, sel, &r, sizeof(r), NULL, 0, NULL, 0, NULL, 0);
}

static void esp_make_click_through(uint64_t win)
{
    if (!r_is_objc_ptr(win)) return;
    r_msg2_main(win, "setUserInteractionEnabled:", 0, 0, 0, 0);
    r_msg2_main(win, "setMultipleTouchEnabled:", 0, 0, 0, 0);
    r_msg2_main(win, "setExclusiveTouch:", 0, 0, 0, 0);
    const char *selectors[] = {
        "_setWindowIgnoresHitTest:", "setWindowIgnoresHitTest:",
        "_setIgnoresHitTesting:", "setIgnoresHitTesting:", "setIgnoresHitTest:",
    };
    for (size_t i = 0; i < sizeof(selectors) / sizeof(selectors[0]); i++) {
        if (r_responds_main(win, selectors[i])) {
            r_msg2_main(win, selectors[i], 1, 0, 0, 0);
        }
    }
}

static uint64_t esp_key_window(uint64_t app)
{
    uint64_t w = r_msg2_main(app, "keyWindow", 0, 0, 0, 0);
    if (r_is_objc_ptr(w)) return w;
    uint64_t wins = r_msg2_main(app, "windows", 0, 0, 0, 0);
    uint64_t cnt = r_is_objc_ptr(wins) ? r_msg2_main(wins, "count", 0, 0, 0, 0) : 0;
    if (cnt > 0 && cnt < 64) return r_msg2_main(wins, "objectAtIndex:", 0, 0, 0, 0);
    return 0;
}

static uint64_t esp_nsstring(const char *s)
{
    return s ? r_nsstr_retained(s) : 0;
}

bool esp_overlay_installed(void) { return g_installed && g_win != 0; }

bool esp_overlay_install(int level)
{
    if (g_installed) return true;
    g_level = level;
    r_settle_set_mode(2);   // async-only settle: avoid long sleeps per call

    uint64_t appCls = r_class("UIApplication");
    if (!r_is_objc_ptr(appCls)) { printf("[ESP-OV] no UIApplication\n"); return false; }
    uint64_t app = r_msg2_main(appCls, "sharedApplication", 0, 0, 0, 0);
    if (!r_is_objc_ptr(app)) { printf("[ESP-OV] no app\n"); return false; }
    uint64_t keyWin = esp_key_window(app);
    if (!r_is_objc_ptr(keyWin)) { printf("[ESP-OV] no keyWindow\n"); return false; }
    uint64_t scene = r_msg2_main(keyWin, "windowScene", 0, 0, 0, 0);
    if (!r_is_objc_ptr(scene)) { printf("[ESP-OV] no scene\n"); return false; }

    uint64_t winCls = r_class("UIWindow");
    uint64_t alloc = r_msg2_main(winCls, "alloc", 0, 0, 0, 0);
    uint64_t win = r_msg2_main(alloc, "initWithWindowScene:", scene, 0, 0, 0);
    if (!r_is_objc_ptr(win)) { printf("[ESP-OV] window init failed\n"); return false; }

    uint64_t UIColor = r_class("UIColor");
    uint64_t clear = r_msg2_main(UIColor, "clearColor", 0, 0, 0, 0);
    if (r_is_objc_ptr(clear)) r_msg2_main(win, "setBackgroundColor:", clear, 0, 0, 0);
    double wlevel = (level >= 2) ? 10000000.0 : 999999.0;
    esp_send_double_main(win, "setWindowLevel:", wlevel);
    esp_make_click_through(win);

    // Read window bounds for W2S.
    ESPRect wb = {0, 0, 0, 0};
    bool got = r_msg2_main_struct_ret(win, "bounds", &wb, sizeof(wb), NULL, 0, NULL, 0, NULL, 0, NULL, 0);
    if (got && wb.w > 10 && wb.h > 10) {
        esp_game_set_screen((int)wb.w, (int)wb.h);
        printf("[ESP-OV] win=%#llx level=%.0f bounds=%.0fx%.0f\n",
               (unsigned long long)win, wlevel, wb.w, wb.h);
    } else {
        printf("[ESP-OV] win=%#llx level=%.0f bounds unread\n", (unsigned long long)win, wlevel);
    }

    // Create pool of box views + labels.
    uint64_t UIView = r_class("UIView");
    uint64_t UILabel = r_class("UILabel");
    uint64_t red = r_msg2_main(UIColor, "redColor", 0, 0, 0, 0);
    uint64_t green = r_msg2_main(UIColor, "greenColor", 0, 0, 0, 0);
    uint64_t white = r_msg2_main(UIColor, "whiteColor", 0, 0, 0, 0);
    uint64_t cgRed = r_is_objc_ptr(red) ? r_msg2_main(red, "CGColor", 0, 0, 0, 0) : 0;
    uint64_t cgGreen = r_is_objc_ptr(green) ? r_msg2_main(green, "CGColor", 0, 0, 0, 0) : 0;
    uint64_t font = 0;
    {
        double fsz = 10.0;
        uint64_t UIFont = r_class("UIFont");
        if (r_is_objc_ptr(UIFont)) {
            font = r_msg2_main_raw(UIFont, "systemFontOfSize:", &fsz, sizeof(fsz), NULL, 0, NULL, 0, NULL, 0);
        }
    }
    for (int i = 0; i < ESP_POOL; i++) {
        uint64_t b = r_msg2_main(r_msg2_main(UIView, "alloc", 0, 0, 0, 0), "init", 0, 0, 0, 0);
        if (r_is_objc_ptr(b)) {
            r_msg2_main(b, "setBackgroundColor:", clear, 0, 0, 0);
            r_msg2_main(b, "setUserInteractionEnabled:", 0, 0, 0, 0);
            r_msg2_main(b, "setHidden:", 1, 0, 0, 0);
            r_msg2_main(b, "setTag:", ESP_BOX_TAG_BASE + i, 0, 0, 0);
            uint64_t layer = r_msg2_main(b, "layer", 0, 0, 0, 0);
            if (r_is_objc_ptr(layer)) {
                esp_send_double_main(layer, "setBorderWidth:", 2.0);
                if (cgRed) r_msg2_main(layer, "setBorderColor:", cgGreen ? cgRed : cgRed, 0, 0, 0);
            }
            r_msg2_main(win, "addSubview:", b, 0, 0, 0);
            g_boxes[i] = b;
        }
        uint64_t l = 0;
        if (r_is_objc_ptr(UILabel)) {
            l = r_msg2_main(r_msg2_main(UILabel, "alloc", 0, 0, 0, 0), "init", 0, 0, 0, 0);
            if (r_is_objc_ptr(l)) {
                r_msg2_main(l, "setBackgroundColor:", clear, 0, 0, 0);
                r_msg2_main(l, "setTextColor:", white, 0, 0, 0);
                r_msg2_main(l, "setUserInteractionEnabled:", 0, 0, 0, 0);
                r_msg2_main(l, "setHidden:", 1, 0, 0, 0);
                r_msg2_main(l, "setTextAlignment:", 1, 0, 0, 0);
                if (font) r_msg2_main(l, "setFont:", font, 0, 0, 0);
                r_msg2_main(win, "addSubview:", l, 0, 0, 0);
            }
        }
        g_labels[i] = l;
        g_last_text[i][0] = 0;
        g_last_vis[i] = -1;
    }
    // Status label top-left.
    uint64_t sl = r_msg2_main(r_msg2_main(UILabel, "alloc", 0, 0, 0, 0), "init", 0, 0, 0, 0);
    if (r_is_objc_ptr(sl)) {
        uint64_t black = r_msg2_main(UIColor, "blackColor", 0, 0, 0, 0);
        if (r_is_objc_ptr(black)) r_msg2_main(sl, "setBackgroundColor:", black, 0, 0, 0);
        r_msg2_main(sl, "setTextColor:", white, 0, 0, 0);
        r_msg2_main(sl, "setUserInteractionEnabled:", 0, 0, 0, 0);
        r_msg2_main(sl, "setNumberOfLines:", 2, 0, 0, 0);
        r_msg2_main(sl, "setTextAlignment:", 0, 0, 0, 0);
        if (font) r_msg2_main(sl, "setFont:", font, 0, 0, 0);
        r_msg2_main(win, "addSubview:", sl, 0, 0, 0);
        esp_send_rect_main(sl, "setFrame:", 8.0, 30.0, 360.0, 32.0);
        g_status = sl;
    }

    g_win = win;
    g_installed = 1;
    r_msg2_main(win, "setHidden:", 0, 0, 0, 0);
    printf("[ESP-OV] installed level=%d win=%#llx\n", level, (unsigned long long)win);
    return true;
}

void esp_overlay_teardown(void)
{
    if (g_win && r_is_objc_ptr(g_win)) {
        r_msg2_main(g_win, "setHidden:", 1, 0, 0, 0);
        r_msg2_main(g_win, "removeFromSuperview", 0, 0, 0, 0);
    }
    g_win = 0;
    g_status = 0;
    memset(g_boxes, 0, sizeof(g_boxes));
    memset(g_labels, 0, sizeof(g_labels));
    g_installed = 0;
    printf("[ESP-OV] teardown\n");
}

static void esp_overlay_set_hidden(int i, int hidden)
{
    if (g_last_vis[i] == !hidden) return;
    g_last_vis[i] = !hidden;
    uint64_t b = g_boxes[i], l = g_labels[i];
    if (r_is_objc_ptr(b)) r_msg2_main_async(b, "setHidden:", hidden ? 1 : 0, 0, 0, 0);
    if (r_is_objc_ptr(l)) r_msg2_main_async(l, "setHidden:", hidden ? 1 : 0, 0, 0, 0);
}

void esp_overlay_update(ESPSnapshot *snap, ESPEntity *ents, int n)
{
    (void)snap;
    if (!esp_overlay_installed()) return;
    int used = 0;
    for (int i = 0; i < n && used < ESP_POOL; i++) {
        ESPEntity *e = &ents[i];
        if (e->is_self || !e->visible || e->box_h <= 0 || e->box_w <= 0) continue;
        int idx = used++;
        uint64_t b = g_boxes[idx], l = g_labels[idx];
        if (r_is_objc_ptr(b)) {
            esp_send_rect_async(b, "setFrame:", e->box_x, e->box_y, e->box_w, e->box_h);
        }
        esp_overlay_set_hidden(idx, 0);
        if (r_is_objc_ptr(l)) {
            char txt[80];
            if (e->maxhp > 0.0f)
                snprintf(txt, sizeof(txt), "%s %.0f/%.0f %.0fm", e->name, e->hp, e->maxhp, e->dist);
            else
                snprintf(txt, sizeof(txt), "%s %.0fm", e->name, e->dist);
            if (strcmp(g_last_text[idx], txt) != 0) {
                snprintf(g_last_text[idx], sizeof(g_last_text[idx]), "%s", txt);
                uint64_t s = esp_nsstring(txt);
                if (s) r_msg2_main_async(l, "setText:", s, 0, 0, 0);
            }
            esp_send_rect_async(l, "setFrame:", e->box_x - 20.0, e->box_y - 14.0, e->box_w + 40.0, 14.0);
        }
    }
    for (int i = used; i < ESP_POOL; i++) esp_overlay_set_hidden(i, 1);
}

void esp_overlay_status(const char *text)
{
    if (!esp_overlay_installed() || !r_is_objc_ptr(g_status) || !text) return;
    if (strcmp(g_last_status, text) == 0) return;
    snprintf(g_last_status, sizeof(g_last_status), "%s", text);
    uint64_t s = esp_nsstring(text);
    if (s) r_msg2_main_async(g_status, "setText:", s, 0, 0, 0);
}
