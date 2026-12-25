#pragma once

#include <stddef.h>
#include <stdint.h>

#if !defined(CALL_PARTS_BUILD)
#define CALL_PARTS_API
#elif defined(_WIN32)
#define CALL_PARTS_API __declspec(dllexport)
#else
#define CALL_PARTS_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

CALL_PARTS_API size_t call_parts_read_sound(const uint8_t *_Nonnull bytes, size_t count);
CALL_PARTS_API size_t call_parts_read_film(const char *_Nonnull container, const uint8_t *_Nonnull bytes, size_t count);
CALL_PARTS_API size_t call_parts_copy_answer(uint8_t *_Nonnull bytes, size_t capacity);

#ifdef __cplusplus
}
#endif
