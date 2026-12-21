#ifndef WIDGET_RENDER_NATIVE_H
#define WIDGET_RENDER_NATIVE_H
#include <stdbool.h>
#include <stdint.h>
#include <IOSurface/IOSurfaceRef.h>

bool WRSurfaceApplyColorMatrix(IOSurfaceRef surface, const int16_t *coefficients, size_t coefficientCount, int32_t divisor);

#endif
