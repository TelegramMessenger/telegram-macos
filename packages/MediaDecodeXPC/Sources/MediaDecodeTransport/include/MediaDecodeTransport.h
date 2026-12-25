#ifndef MEDIA_DECODE_TRANSPORT_H
#define MEDIA_DECODE_TRANSPORT_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <CoreFoundation/CoreFoundation.h>

CF_ASSUME_NONNULL_BEGIN

CFDataRef _Nullable MDFileCopyBytes(int descriptor, size_t count) CF_RETURNS_RETAINED;
#if !defined(__swift__)
CFDataRef _Nullable MDDataCreateTakingBytes(void *_Nullable bytes, size_t count) CF_RETURNS_RETAINED;
#endif

CF_ASSUME_NONNULL_END
#endif
