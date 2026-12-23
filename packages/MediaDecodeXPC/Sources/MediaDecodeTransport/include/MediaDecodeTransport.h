#ifndef MEDIA_DECODE_TRANSPORT_H
#define MEDIA_DECODE_TRANSPORT_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreVideo/CoreVideo.h>
#include <IOSurface/IOSurfaceRef.h>

CF_ASSUME_NONNULL_BEGIN

size_t MDRingSize(size_t capacity);
bool MDRingInitialize(IOSurfaceRef ring, size_t capacity);
size_t MDRingWrite(IOSurfaceRef ring, size_t capacity, CFDataRef data, size_t offset, size_t count);
CFDataRef _Nullable MDRingRead(IOSurfaceRef ring, size_t capacity, size_t count) CF_RETURNS_RETAINED;
int64_t MDSurfacePlaneOffset(IOSurfaceRef surface, size_t plane);
bool MDPixelBufferCopyBGRA(CVPixelBufferRef source, CVPixelBufferRef destination);
CGDataProviderRef _Nullable MDPixelBufferCreateDataProvider(CVPixelBufferRef buffer, size_t count) CF_RETURNS_RETAINED;
bool MDPixelBufferResampleYUV(CVPixelBufferRef source, CVPixelBufferRef output, float shift, bool horizontalChroma, size_t maximumSurfaceBytes);
CFDataRef _Nullable MDPixelBufferCreateWebM(CVPixelBufferRef buffer, size_t width, size_t height, size_t bytesPerRow, bool unpremultiply, bool softwareVP9) CF_RETURNS_RETAINED;
bool MDCrashInstall(void);
uintptr_t MDCrashEnter(IOSurfaceRef _Nullable board, size_t offset);
void MDCrashLeave(uintptr_t previous);
CFDataRef _Nullable MDFileCopyBytes(int descriptor, size_t count) CF_RETURNS_RETAINED;
#if !defined(__swift__)
CFDataRef _Nullable MDDataCreateTakingBytes(void *_Nullable bytes, size_t count) CF_RETURNS_RETAINED;
size_t MDRingWriteBytes(IOSurfaceRef ring, size_t capacity, const void *_Nullable source, size_t count);
#endif

CF_ASSUME_NONNULL_END
#endif
