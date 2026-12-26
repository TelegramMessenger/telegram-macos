#ifndef CALL_MEDIA_H
#define CALL_MEDIA_H

#include <stddef.h>
#include <stdint.h>

#ifndef __clang__
#define _Nonnull
#endif

#if !defined(CALL_MEDIA_BUILD)
#define CALL_MEDIA_API
#elif defined(_WIN32)
#define CALL_MEDIA_API __declspec(dllexport)
#else
#define CALL_MEDIA_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef uint64_t CallMediaID;

CALL_MEDIA_API void call_media_prepare(void);
CALL_MEDIA_API CallMediaID call_media_open(uint16_t kind, const uint8_t *_Nonnull bytes, size_t count);
CALL_MEDIA_API size_t call_media_ask(CallMediaID decoder, const uint8_t *_Nonnull bytes, size_t count);
CALL_MEDIA_API size_t call_media_copy_answer(CallMediaID decoder, uint8_t *_Nonnull bytes, size_t capacity);
CALL_MEDIA_API void call_media_close(CallMediaID decoder);

#ifdef __cplusplus
}
#endif

#endif
