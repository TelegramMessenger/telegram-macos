#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
#define TLOTTIE_NATIVE_NOEXCEPT noexcept
extern "C" {
#else
#define TLOTTIE_NATIVE_NOEXCEPT
#endif

typedef struct tlottie_native_animation tlottie_native_animation;
typedef struct tlottie_native_key_path tlottie_native_key_path;

typedef struct {
    int32_t width;
    int32_t height;
    int32_t frames;
    int32_t rate;
} tlottie_native_size;

tlottie_native_animation *tlottie_native_open(const uint8_t *json, size_t count) TLOTTIE_NATIVE_NOEXCEPT;
void tlottie_native_close(tlottie_native_animation *animation) TLOTTIE_NATIVE_NOEXCEPT;
tlottie_native_size tlottie_native_measure(const tlottie_native_animation *animation) TLOTTIE_NATIVE_NOEXCEPT;
bool tlottie_native_draw(tlottie_native_animation *animation, int32_t index, uint8_t *buffer, int32_t width, int32_t height, int32_t bytesPerRow) TLOTTIE_NATIVE_NOEXCEPT;

tlottie_native_key_path *tlottie_native_key_path_new(const char *text) TLOTTIE_NATIVE_NOEXCEPT;
void tlottie_native_key_path_free(tlottie_native_key_path *path) TLOTTIE_NATIVE_NOEXCEPT;
bool tlottie_native_key_path_enter(const tlottie_native_key_path *path, const char *name, size_t *depth) TLOTTIE_NATIVE_NOEXCEPT;
bool tlottie_native_key_path_selects(const tlottie_native_key_path *path, const char *name, size_t depth) TLOTTIE_NATIVE_NOEXCEPT;

#ifdef __cplusplus
}
#endif
