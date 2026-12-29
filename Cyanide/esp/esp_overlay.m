#import "esp_overlay.h"
#import "../tweaks/remote_objc.h"
#import "../TaskRop/RemoteCall.h"
#import <string.h>
#import <stdio.h>
#import <math.h>
#import "../LogTextView.h"

typedef struct { double x, y, w, h; } ESPRect;

static uint64_t g_win = 0;
static uint64_t g_status = 0;
static char g_last_status[240];
static int g_installed = 0;
static int g_level = 1;
static int g_screenW = 390, g_screenH = 844;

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

static void esp_make_click_through(uint64_t win)
{
    if (!r_is_objc_ptr(win)) return;
    r_msg2_main(win, "setUserInteractionEnabled:", 0, 0, 0, 0);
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

bool esp_overlay_installed(void) { return g_installed && g_win != 0; }

bool esp_overlay_install(int level)
{
    if (g_installed) return true;
    g_level = level;
    r_settle_set_mode(2);

    uint64_t appCls = r_class("UIApplication");
    if (!r_is_objc_ptr(appCls)) { printf("[ESP-OV] no UIApplication\n"); return false; }
    uint64_t app = r_msg2_main(appCls, "sharedApplication", 0, 0, 0, 0);
    if (!r_is_objc_ptr(app)) { printf("[ESP-OV] no app\n"); return false; }
    uint64_t keyWin = r_msg2_main(app, "keyWindow", 0, 0, 0, 0);
    if (!r_is_objc_ptr(keyWin)) {
        uint64_t wins = r_msg2_main(app, "windows", 0, 0, 0, 0);
        uint64_t cnt = r_is_objc_ptr(wins) ? r_msg2_main(wins, "count", 0, 0, 0, 0) : 0;
        if (cnt > 0 && cnt < 64) keyWin = r_msg2_main(wins, "objectAtIndex:", 0, 0, 0, 0);
    }
    if (!r_is_objc_ptr(keyWin)) { printf("[ESP-OV] no keyWindow\n"); return false; }
    uint64_t scene = r_msg2_main(keyWin, "windowScene", 0, 0, 0, 0);
    if (!r_is_objc_ptr(scene)) { printf("[ESP-OV] no scene\n"); return false; }
    uint64_t win = r_msg2_main(r_msg2_main(r_class("UIWindow"), "alloc", 0, 0, 0, 0),
                               "initWithWindowScene:", scene, 0, 0, 0);
    if (!r_is_objc_ptr(win)) { printf("[ESP-OV] window init failed\n"); return false; }

    uint64_t UIColor = r_class("UIColor");
    uint64_t clear = r_msg2_main(UIColor, "clearColor", 0, 0, 0, 0);
    if (r_is_objc_ptr(clear)) r_msg2_main(win, "setBackgroundColor:", clear, 0, 0, 0);
    double wlevel = (level >= 2) ? 10000000.0 : 999999.0;
    esp_send_double_main(win, "setWindowLevel:", wlevel);
    esp_make_click_through(win);
    ESPRect wb = {0, 0, 0, 0};
    if (r_msg2_main_struct_ret(win, "bounds", &wb, sizeof(wb), NULL, 0, NULL, 0, NULL, 0, NULL, 0)
        && wb.w > 10 && wb.h > 10) {
        g_screenW = (int)wb.w; g_screenH = (int)wb.h;
    }
    esp_game_set_screen(g_screenW, g_screenH);
    printf("[ESP-OV] win=%#llx level=%.0f bounds=%dx%d\n",
           (unsigned long long)win, wlevel, g_screenW, g_screenH);

    // Minimal overlay for first bring-up: one status label.
    uint64_t UILabel = r_class("UILabel");
    uint64_t label = r_is_objc_ptr(UILabel)
        ? r_msg2_main(r_msg2_main(UILabel, "alloc", 0, 0, 0, 0), "init", 0, 0, 0, 0) : 0;
    if (!r_is_objc_ptr(label)) { printf("[ESP-OV] label failed\n"); return false; }
    uint64_t white = r_msg2_main(UIColor, "whiteColor", 0, 0, 0, 0);
    uint64_t black = r_msg2_main(UIColor, "blackColor", 0, 0, 0, 0);
    if (r_is_objc_ptr(black)) r_msg2_main(label, "setBackgroundColor:", black, 0, 0, 0);
    if (r_is_objc_ptr(white)) r_msg2_main(label, "setTextColor:", white, 0, 0, 0);
    r_msg2_main(label, "setUserInteractionEnabled:", 0, 0, 0, 0);
    r_msg2_main(label, "setNumberOfLines:", 3, 0, 0, 0);
    esp_send_rect_main(label, "setFrame:", 8.0, 40.0, (double)g_screenW - 16.0, 56.0);
    r_msg2_main(win, "addSubview:", label, 0, 0, 0);
    g_status = label;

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
    }
    g_win = 0;
    g_status = 0;
    g_installed = 0;
    printf("[ESP-OV] teardown\n");
}

void esp_overlay_update(ESPSnapshot *snap, ESPEntity *ents, int n)
{
    (void)snap; (void)ents; (void)n;
}

void esp_overlay_status(const char *text)
{
    if (!esp_overlay_installed() || !r_is_objc_ptr(g_status) || !text) return;
    if (strcmp(g_last_status, text) == 0) return;
    snprintf(g_last_status, sizeof(g_last_status), "%s", text);
    uint64_t s = r_nsstr_retained(text);
    if (s) r_msg2_main_async(g_status, "setText:", s, 0, 0, 0);
}
