#include "CLoomPlayback.h"

typedef struct { const uint8_t *ptr; size_t len; } PlaybackBytes;
typedef struct { uint8_t *ptr; size_t len; } PlaybackBuffer;

uint64_t client_playback_answer(PlaybackBytes request);
bool client_playback_take(PlaybackBuffer reply);

uint64_t playback_answer(const uint8_t *request, size_t count) { return client_playback_answer((PlaybackBytes){ request, count }); }

bool playback_take(uint8_t *reply, size_t count) { return client_playback_take((PlaybackBuffer){ reply, count }); }
