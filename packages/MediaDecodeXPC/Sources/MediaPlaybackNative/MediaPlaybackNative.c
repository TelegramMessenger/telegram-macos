#include "MediaPlaybackNative.h"

typedef struct { const uint8_t *ptr; size_t len; } PlaybackBytes;
typedef struct { uint8_t *ptr; size_t len; } PlaybackBuffer;

uint64_t media_playback_answer(PlaybackBytes request);
uint64_t media_playback_inspect(PlaybackBytes request);
bool media_playback_take(PlaybackBuffer reply);

uint64_t playback_answer(const uint8_t *request, size_t count) { return media_playback_answer((PlaybackBytes){ request, count }); }

uint64_t playback_inspect(const uint8_t *request, size_t count) { return media_playback_inspect((PlaybackBytes){ request, count }); }

bool playback_take(uint8_t *reply, size_t count) { return media_playback_take((PlaybackBuffer){ reply, count }); }
