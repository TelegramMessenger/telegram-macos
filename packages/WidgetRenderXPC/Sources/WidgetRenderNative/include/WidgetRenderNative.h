#ifndef WIDGET_RENDER_NATIVE_H
#define WIDGET_RENDER_NATIVE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#if defined(__APPLE__)
#include <IOSurface/IOSurfaceRef.h>
#endif

bool WRPixelsApplyColorMatrix(uint8_t *pixels, size_t length, size_t width, size_t height, size_t bytesPerRow, const int16_t *coefficients, size_t coefficientCount, int32_t divisor);

#if defined(__APPLE__)
bool WRSurfaceApplyColorMatrix(IOSurfaceRef surface, const int16_t *coefficients, size_t coefficientCount, int32_t divisor);
#endif

#endif
