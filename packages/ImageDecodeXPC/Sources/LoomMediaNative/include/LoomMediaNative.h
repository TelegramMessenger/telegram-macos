#ifndef LOOM_MEDIA_NATIVE_H
#define LOOM_MEDIA_NATIVE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

bool loom_picture_read(const uint8_t *_Nonnull bytes, size_t count, uint8_t *_Nonnull rgba, size_t capacity, uint32_t *_Nonnull width, uint32_t *_Nonnull height);

#endif
