#pragma once
#ifndef _WIN32
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct { const uint8_t *_Nonnull data; size_t length; } ClientOutputSamples;
typedef struct { uint8_t *_Nonnull data; size_t length; } ClientOutputNames;

bool client_output_served(void);
int32_t client_output_open(uint32_t output, uint32_t rate, uint32_t channels, void (*_Nonnull wants)(uint32_t output));
size_t client_output_need(uint32_t output);
ptrdiff_t client_output_put(uint32_t output, ClientOutputSamples samples);
static inline ptrdiff_t client_output_write(uint32_t output, const uint8_t *_Nonnull samples, size_t count) {
    return client_output_put(output, (ClientOutputSamples){samples, count});
}
void client_output_run(uint32_t output, bool running);
void client_output_flush(uint32_t output);
void client_output_gain(uint32_t output, float gain);
void client_output_speed(uint32_t output, double speed);
int32_t client_output_state(uint32_t output);
double client_output_played(uint32_t output);
void client_output_close(uint32_t output);
int32_t client_output_watch(uint32_t output, void (*_Nonnull changed)(uint32_t output));
void client_output_unwatch(uint32_t output);
ptrdiff_t client_output_devices(ClientOutputNames names);
static inline ptrdiff_t client_output_list(uint8_t *_Nonnull names, size_t count) {
    return client_output_devices((ClientOutputNames){names, count});
}
#endif
