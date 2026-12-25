#ifndef MEDIA_PLAYBACK_NATIVE_H
#define MEDIA_PLAYBACK_NATIVE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

uint64_t playback_answer(const uint8_t *_Nonnull request, size_t count);
uint64_t playback_inspect(const uint8_t *_Nonnull request, size_t count);
bool playback_take(uint8_t *_Nonnull reply, size_t count);
uint64_t film_answer(const uint8_t *_Nonnull request, size_t count);
bool film_take(uint64_t film, uint8_t *_Nonnull reply, size_t count);

#endif
