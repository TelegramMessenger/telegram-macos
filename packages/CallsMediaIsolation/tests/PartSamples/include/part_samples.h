#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

size_t part_samples_sound(int32_t speakers, int32_t seconds, const char *_Nonnull endpoints, uint32_t mask, const uint8_t *_Nullable map, size_t mapCount);
size_t part_samples_film(uint8_t luma, const char *_Nonnull endpoint, int32_t rotation);
size_t part_samples_copy(uint8_t *_Nonnull bytes, size_t capacity);

#ifdef __cplusplus
}
#endif
