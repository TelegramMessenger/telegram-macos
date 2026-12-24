#ifndef PLATFORM_MEDIA_NATIVE_H
#define PLATFORM_MEDIA_NATIVE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreVideo/CoreVideo.h>
#include <IOSurface/IOSurfaceRef.h>

CF_ASSUME_NONNULL_BEGIN

int64_t PMNSurfacePlaneOffset(IOSurfaceRef surface, size_t plane);
CGDataProviderRef _Nullable PMNPixelBufferCreateDataProvider(CVPixelBufferRef buffer, size_t count) CF_RETURNS_RETAINED;
bool PMNPixelBufferResampleYUV(CVPixelBufferRef source, CVPixelBufferRef output, float shift, bool horizontalChroma, size_t maximumSurfaceBytes);
CFDataRef _Nullable PMNPixelBufferCreateWebM(CVPixelBufferRef buffer, size_t width, size_t height, size_t bytesPerRow, bool unpremultiply, bool softwareVP9) CF_RETURNS_RETAINED;
#if !defined(__swift__)
CFDataRef _Nullable PMNDataCreateTakingBytes(void *_Nullable bytes, size_t count) CF_RETURNS_RETAINED;
#endif

CF_ASSUME_NONNULL_END
#endif
