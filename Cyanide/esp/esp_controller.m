#import "esp_controller.h"
#import "esp_kernel.h"
#import "esp_game.h"
#import "esp_overlay.h"
#import "../TaskRop/RemoteCall.h"
#import "../kexploit/krw.h"
#import "../tweaks/remote_objc.h"
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <unistd.h>
#import <stdio.h>
#import <string.h>
#import <time.h>
#import "../LogTextView.h"

static volatile int g_esp_run = 0;
static volatile int g_esp_started = 0;

static double esp_ctrl_now(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

bool esp_is_running(void) { return g_esp_run != 0 || g_esp_started != 0; }

void esp_request_stop(void) { g_esp_run = 0; }
void esp_stop(void)
{
    g_esp_run = 0;
    usleep(200000);
}

static void esp_loop(void)
{
    @autoreleasepool {
        bool session = false;
        for (int attempt = 1; attempt <= 2; attempt++) {
            remote_call_set_next_init_target_threads("SpringBoard", 1);
            int rc = init_remote_call_original_thread_only_with_first_exception_timeout(
                "SpringBoard", false, 8000);
            printf("[ESP] init_remote_call attempt=%d rc=%d\n", attempt, rc);
            if (rc == 0) { session = true; break; }
            usleep(800000);
        }
        if (!session) {
            printf("[ESP] SpringBoard RemoteCall init failed\n");
            __sync_lock_release(&g_esp_started);
            return;
        }
        int level = (int)[[NSUserDefaults standardUserDefaults] integerForKey:@"ESPOverlayLevel"];
        if (level < 1 || level > 3) level = 1;
        g_esp_run = 1;
        esp_game_reset();
        if (!esp_overlay_install(level)) {
            printf("[ESP] overlay install failed\n");
            g_esp_run = 0;
            destroy_remote_call();
            __sync_lock_release(&g_esp_started);
            return;
        }
        ESPEntity ents[ESP_MAX_ENTITIES];
        ESPSnapshot snap;
        double lastStatus = 0;
        int frames = 0;
        while (g_esp_run) {
            double t0 = esp_ctrl_now();
            bool batched = krw_batch_begin();
            int n = esp_game_snapshot(ents, ESP_MAX_ENTITIES, &snap);
            if (batched) krw_batch_end();
            double ms = (esp_ctrl_now() - t0) * 1000.0;
            frames++;
            esp_overlay_update(&snap, ents, n);
            double now = esp_ctrl_now();
            if (now - lastStatus >= 1.5) {
                lastStatus = now;
                char st[240];
                const char *nm = "none";
                float nhp = 0, nmx = 0, nd = 0;
                for (int i = 0; i < n; i++) {
                    if (ents[i].is_self || !ents[i].visible) continue;
                    nm = ents[i].name; nhp = ents[i].hp; nmx = ents[i].maxhp; nd = ents[i].dist;
                    break;
                }
                snprintf(st, sizeof(st), "ESP L%d A%d C%d V%d %.0fms %s | %s %.0f/%.0f %.0fm",
                         level, snap.actorCount, snap.charCount, snap.visibleCount, ms,
                         snap.err[0] ? snap.err : "ok", nm, nhp, nmx, nd);
                esp_overlay_status(st);
                printf("[ESP] frame=%d %s\n", frames, st);
            }
            usleep(150000);
        }
        esp_overlay_teardown();
        destroy_remote_call();
        esp_game_reset();
        esp_kernel_detach();
        g_esp_run = 0;
        __sync_lock_release(&g_esp_started);
        printf("[ESP] loop stopped\n");
    }
}

void esp_start(void)
{
    if (g_esp_started) return;
    if (!__sync_lock_test_and_set(&g_esp_started, 1)) {
        printf("[ESP] starting\n");
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            esp_loop();
        });
    }
}
