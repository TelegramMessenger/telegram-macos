#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct { const int16_t *_Nonnull data; size_t length; } ClientSoundSamples;

bool client_sound_start(uint32_t rate, uint32_t channels);
int32_t client_sound_state(void);
bool client_sound_push(ClientSoundSamples samples);
static inline bool client_sound_play(const int16_t *_Nonnull samples, size_t count) {
    return client_sound_push((ClientSoundSamples){samples, count});
}
void client_sound_pause(bool paused);
void client_sound_adjust(double speed, float volume);
void client_sound_clear(void);
double client_sound_played(void);
double client_sound_queued(void);
void client_sound_stop(void);
