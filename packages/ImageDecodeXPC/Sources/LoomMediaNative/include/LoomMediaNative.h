#ifndef LOOM_MEDIA_NATIVE_H
#define LOOM_MEDIA_NATIVE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

bool loom_picture_decode(const uint8_t *_Nonnull bytes, size_t count, uint8_t *_Nonnull rgba, size_t capacity, uint32_t *_Nonnull width, uint32_t *_Nonnull height);
bool loom_picture_shrink(const uint8_t *_Nonnull rgba, size_t count, uint32_t width, uint32_t height, uint8_t *_Nonnull out, size_t capacity, uint32_t columns, uint32_t rows);
uint64_t loom_animation_open(const uint8_t *_Nonnull bytes, size_t count, uint32_t *_Nonnull frames);
double loom_animation_start(uint64_t animation, uint32_t frame);
bool loom_animation_read(uint64_t animation, uint32_t frame, uint8_t *_Nonnull rgba, size_t capacity);
void loom_animation_close(uint64_t animation);

#endif
