#ifndef ESP_GAME_H
#define ESP_GAME_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#define ESP_MAX_ENTITIES 96

typedef struct {
    uint64_t actor;
    char name[48];
    float hp, maxhp;
    float wx, wy, wz;
    float dist;
    float sx, sy;       // screen position (feet)
    float box_x, box_y, box_w, box_h;
    int visible;
    int is_self;
    int has_ps;
} ESPEntity;

typedef struct {
    int valid;
    float camx, camy, camz;
    float pitch, yaw, roll, fov;
    int screenW, screenH;
    int actorCount;
    int charCount;
    int visibleCount;
    uint64_t world, pl, pc, pawn;
    float px, py, pz;
    char err[80];
} ESPSnapshot;

void esp_game_reset(void);
void esp_game_set_screen(int w, int h);
void esp_game_set_w2s(int pitch_down, int fov_vertical);
int esp_game_snapshot(ESPEntity *out, int cap, ESPSnapshot *snap);

#endif
