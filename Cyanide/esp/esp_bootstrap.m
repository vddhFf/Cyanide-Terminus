#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <unistd.h>
#import <stdio.h>
#import "esp_controller.h"
#import "../kexploit/kexploit_opa334.h"
#import "../kexploit/kutils.h"
#import "../DSKeepAlive.h"
#import "../SettingsViewController.h"
#import "../LogTextView.h"

static volatile int g_esp_fg = 0;

@interface ESPBootstrap : NSObject
@end

@implementation ESPBootstrap
+ (void)load
{
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                usingBlock:^(__unused NSNotification *n) {
        g_esp_fg = 1;
        printf("[ESP] app active\n");
    }];
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil
                usingBlock:^(__unused NSNotification *n) {
        g_esp_fg = 0;
        printf("[ESP] app resigned active\n");
    }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil
                usingBlock:^(__unused NSNotification *n) {
        if (esp_is_running()) {
            ds_keepalive_apply_enabled(YES);
            settings_background_live_arm("esp");
            printf("[ESP] background keepalive armed\n");
        }
    }];
    [nc addObserverForName:UIApplicationWillTerminateNotification object:nil queue:nil
                usingBlock:^(__unused NSNotification *n) {
        esp_request_stop();
    }];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        int activeTicks = 0;
        for (;;) {
            usleep(500000);
            if (!esp_is_running() && g_esp_fg && kexploit_krw_ready()) {
                activeTicks++;
                if (activeTicks >= 8) {
                    activeTicks = 0;
                    printf("[ESP] KRW ready, autostart\n");
                    esp_start();
                }
            } else if (!kexploit_krw_ready()) {
                activeTicks = 0;
            }
        }
    });
}
@end
