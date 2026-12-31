#pragma once
#ifndef _WIN32
#include <stddef.h>
#include <stdint.h>

typedef struct { uint8_t *_Nonnull data; size_t length; } ClientMicrophoneSamples;

int32_t client_microphone_open(uint32_t microphone, int32_t number, void (*_Nonnull changed)(uint32_t microphone));
ptrdiff_t client_microphone_read(uint32_t microphone, ClientMicrophoneSamples samples);
static inline ptrdiff_t client_microphone_take(uint32_t microphone, uint8_t *_Nonnull samples, size_t count) {
    return client_microphone_read(microphone, (ClientMicrophoneSamples){samples, count});
}
void client_microphone_close(uint32_t microphone);
#endif
