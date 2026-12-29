#ifndef ESP_CONTROLLER_H
#define ESP_CONTROLLER_H

#include <stdbool.h>

bool esp_is_running(void);
void esp_start(void);
void esp_stop(void);
void esp_request_stop(void);

#endif
