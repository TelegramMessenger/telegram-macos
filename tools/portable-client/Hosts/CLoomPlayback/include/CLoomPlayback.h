#ifndef CLOOM_PLAYBACK_H
#define CLOOM_PLAYBACK_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

uint64_t playback_answer(const uint8_t *_Nonnull request, size_t count);
bool playback_take(uint8_t *_Nonnull reply, size_t count);

#endif
