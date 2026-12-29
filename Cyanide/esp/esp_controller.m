#import "esp_controller.h"
#import "esp_kernel.h"
#import "esp_game.h"
#import "esp_overlay.h"
#import "../TaskRop/RemoteCall.h"
#import "../kexploit/krw.h"
#import "../tweaks/remote_objc.h"
#import "../LogTextView.h"
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <unistd.h>
#import <stdio.h>
#import <string.h>
#import <time.h>

static volatile int g_esp_run = 0;
static volatile int g_esp_started = 0;

static double esp_ctrl_now(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

bool esp_is_running(void) { return g_esp_run != 0; }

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
            usleep(500000);
        }
        if (!session) {
            printf("[ESP] SpringBoard RemoteCall init failed\n");
            __sync_lock_release(&g_esp_started);
            return;
        }
        int level = (int)[[NSUserDefaults standardUserDefaults] integerForKey:@"ESPOverlayLevel"];
        if (level < 1 || level > 3) level = 1;
        if (!esp_overlay_install(level)) {
            printf("[ESP] overlay install failed\n");
            destroy_remote_call();
            __sync_lock_release(&g_esp_started);
            return;
        }
        esp_game_reset();
        g_esp_run = 1;
        ESPEntity ents[ESP_MAX_ENTITIES];
        ESPSnapshot snap;
        double lastStatus = 0;
        while (g_esp_run) {
            bool batched = krw_batch_begin();
            int n = esp_game_snapshot(ents, ESP_MAX_ENTITIES, &snap);
            if (batched) krw_batch_end();
            esp_overlay_update(&snap, ents, n);
            double now = esp_ctrl_now();
            if (now - lastStatus >= 1.0) {
                lastStatus = now;
                char st[160];
                snprintf(st, sizeof(st), "ESP L%d A%d C%d V%d cam %.0f,%.0f,%.0f fov %.0f %s",
                         level, snap.actorCount, snap.charCount, snap.visibleCount,
                         snap.camx, snap.camy, snap.camz, snap.fov,
                         snap.err[0] ? snap.err : "ok");
                esp_overlay_status(st);
            }
            usleep(120000);
        }
        esp_overlay_teardown();
        destroy_remote_call();
        esp_game_reset();
        esp_kernel_detach();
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
