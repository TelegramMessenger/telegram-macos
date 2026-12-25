#pragma once
#ifndef _WIN32
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct { float *_Nonnull data; size_t length; } ClientCallSoundSamples;

bool client_call_sound_served(void);
int32_t client_call_sound_open(uint32_t id);
ptrdiff_t client_call_sound_read(uint32_t id, ClientCallSoundSamples samples, uint32_t wait_ms);
static inline ptrdiff_t client_call_sound_copy(uint32_t id, float *_Nonnull samples, size_t count, uint32_t wait_ms) {
    return client_call_sound_read(id, (ClientCallSoundSamples){samples, count}, wait_ms);
}
void client_call_sound_close(uint32_t id);
#endif
