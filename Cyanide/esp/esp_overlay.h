#ifndef ESP_OVERLAY_H
#define ESP_OVERLAY_H

#include <stdint.h>
#include <stdbool.h>
#include "esp_game.h"

bool esp_overlay_install(int level);
void esp_overlay_teardown(void);
bool esp_overlay_installed(void);
void esp_overlay_update(ESPSnapshot *snap, ESPEntity *ents, int n);
void esp_overlay_status(const char *text);

#endif
