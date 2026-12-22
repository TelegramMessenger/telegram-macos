#ifndef CLOOM_MEDIA_H
#define CLOOM_MEDIA_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

uint64_t client_media_open(const uint8_t *_Nonnull bytes, size_t count);
bool client_media_frame(uint64_t media, double seconds, uint8_t *_Nonnull rgba, size_t count);
uint32_t loom_media_width(uint64_t media);
uint32_t loom_media_height(uint64_t media);
void loom_media_close(uint64_t media);

#endif
