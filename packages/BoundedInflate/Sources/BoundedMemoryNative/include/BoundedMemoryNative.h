#ifndef BOUNDED_MEMORY_NATIVE_H
#define BOUNDED_MEMORY_NATIVE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreVideo/CoreVideo.h>
#include <IOSurface/IOSurfaceRef.h>

CF_ASSUME_NONNULL_BEGIN

bool BMWordValid(IOSurfaceRef surface, size_t offset);
uint32_t BMWordLoad(IOSurfaceRef surface, size_t offset);
bool BMWordStore(IOSurfaceRef surface, size_t offset, uint32_t value);
#if !defined(__swift__)
uint32_t *_Nullable BMWordAddress(IOSurfaceRef surface, size_t offset);
#endif

bool BMCrashInstall(uint32_t culprit);
bool BMCrashInstalled(void);
uintptr_t BMCrashCurrent(void);
uintptr_t BMCrashContinue(uintptr_t marker);
bool BMCrashSetUnattributed(IOSurfaceRef surface, size_t offset);
uintptr_t BMCrashEnter(IOSurfaceRef _Nullable surface, size_t offset);
void BMCrashLeave(uintptr_t previous);

#ifdef __OBJC__
@class IOSurface;
ptrdiff_t BMSurfaceCapacity(IOSurface *surface);
#endif
bool BMSurfaceRangeValid(IOSurfaceRef surface, size_t offset, size_t count);
bool BMSurfaceZero(IOSurfaceRef surface, size_t offset, size_t count);
bool BMSurfaceWrite(IOSurfaceRef surface, size_t offset, CFDataRef data, size_t sourceOffset, size_t count);
bool BMSurfaceWriteRows(IOSurfaceRef surface, size_t offset, size_t targetRow, CFDataRef data, size_t sourceOffset, size_t sourceRow, size_t rowBytes, size_t rows);
CFDataRef _Nullable BMSurfaceCopyBytes(IOSurfaceRef surface, size_t offset, size_t count) CF_RETURNS_RETAINED;
CFDataRef _Nullable BMSurfaceCreateBytesNoCopy(IOSurfaceRef surface, size_t offset, size_t count, bool useCount) CF_RETURNS_RETAINED;
CFDataRef _Nullable BMSurfaceCreateReadOnlyBytes(IOSurfaceRef surface, size_t count) CF_RETURNS_RETAINED;
CGDataProviderRef _Nullable BMSurfaceCreateDataProvider(IOSurfaceRef surface, size_t offset, size_t count, bool useCount) CF_RETURNS_RETAINED;
CGContextRef _Nullable BMSurfaceCreateBitmapContext(IOSurfaceRef surface, size_t offset, size_t width, size_t height, size_t bitsPerComponent, size_t bytesPerRow, CGColorSpaceRef space, uint32_t bitmapInfo) CF_RETURNS_RETAINED;
CVPixelBufferRef _Nullable BMPixelBufferCreateWithSurface(IOSurfaceRef surface, CFDictionaryRef _Nullable attributes) CF_RETURNS_RETAINED;

CFDataRef _Nullable BMBytesRender(CFDataRef _Nullable prefix, size_t width, size_t height, size_t bitsPerComponent, size_t bytesPerRow, CGColorSpaceRef space, uint32_t bitmapInfo, size_t limit, bool (^CF_NOESCAPE draw)(CGContextRef context)) CF_RETURNS_RETAINED;
CFDataRef _Nullable BMBytesCreateRows(CFDataRef _Nullable prefix, CFDataRef source, size_t sourceOffset, size_t sourceRow, size_t rowBytes, size_t rows, size_t targetRow) CF_RETURNS_RETAINED;
CFDataRef _Nullable BMBytesCreateFromFile(int descriptor, size_t count, bool positional) CF_RETURNS_RETAINED;
CGDataProviderRef _Nullable BMBytesCreateDataProvider(CFDataRef data, size_t offset, size_t count) CF_RETURNS_RETAINED;

void *_Nullable BMContextFromToken(uintptr_t token);
uintptr_t BMContextToken(const void *_Nullable context);

CF_ASSUME_NONNULL_END
#endif
