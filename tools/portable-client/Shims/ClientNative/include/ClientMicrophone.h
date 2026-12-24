#pragma once
#ifdef _WIN32
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct { uint32_t rate, end; } ClientOpened;
typedef struct { uint32_t count, end; bool moved; } ClientRecorded;
typedef struct { int16_t *_Nonnull data; size_t length; } ClientMicrophoneSamples;

ClientOpened client_microphone_open(uint32_t id, const char *_Nonnull endpoint, void (*_Nonnull ready)(uint32_t id));
ClientRecorded client_microphone_read(uint32_t id, ClientMicrophoneSamples samples);
void client_microphone_close(uint32_t id);

static inline ClientRecorded client_microphone_copy(uint32_t id, int16_t *_Nonnull data, size_t length) {
    return client_microphone_read(id, (ClientMicrophoneSamples){data, length});
}
#else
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
