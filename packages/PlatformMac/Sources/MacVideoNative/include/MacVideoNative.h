#ifndef MAC_VIDEO_NATIVE_H
#define MAC_VIDEO_NATIVE_H
#include <stdbool.h>
#include <stddef.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreVideo/CoreVideo.h>

CF_ASSUME_NONNULL_BEGIN

CGDataProviderRef _Nullable MVPixelBufferCreateDataProvider(CVPixelBufferRef buffer, size_t count) CF_RETURNS_RETAINED;
bool MVPixelBufferResampleYUV(CVPixelBufferRef source, CVPixelBufferRef output, float shift, bool horizontalChroma, size_t maximumSurfaceBytes);
CFDataRef _Nullable MVPixelBufferCreateWebM(CVPixelBufferRef buffer, size_t width, size_t height, size_t bytesPerRow, bool unpremultiply, bool softwareVP9) CF_RETURNS_RETAINED;

CF_ASSUME_NONNULL_END
#endif
