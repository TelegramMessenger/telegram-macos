#ifndef CLOOM_MEDIA_H
#define CLOOM_MEDIA_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

uint64_t client_media_open(const uint8_t *_Nonnull bytes, size_t count);
bool client_media_frame(uint64_t media, double seconds, uint8_t *_Nonnull rgba, size_t count);
size_t client_media_photo(const uint8_t *_Nonnull bytes, size_t count, uint32_t edge, uint32_t *_Nonnull width, uint32_t *_Nonnull height, uint8_t *_Nonnull jpeg, size_t capacity);
uint32_t loom_media_width(uint64_t media);
uint32_t loom_media_height(uint64_t media);
uint32_t loom_media_frame_count(uint64_t media);
double loom_media_frame_start(uint64_t media, uint32_t index);
void loom_media_close(uint64_t media);

#endif
