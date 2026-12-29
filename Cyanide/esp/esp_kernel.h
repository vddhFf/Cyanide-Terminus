#ifndef ESP_KERNEL_H
#define ESP_KERNEL_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

bool esp_kernel_attach(void);
void esp_kernel_detach(void);
bool esp_kernel_ready(void);
uint64_t esp_kernel_gslide(void);

bool esp_gread(uint64_t va, void *buf, size_t len);
uint64_t esp_gread64(uint64_t va);

#endif
