#include "WidgetRenderNative.h"
#include <Accelerate/Accelerate.h>

bool WRSurfaceApplyColorMatrix(IOSurfaceRef surface, const int16_t *coefficients, size_t coefficientCount, int32_t divisor) {
    if (coefficients == NULL || coefficientCount != 16 || divisor == 0) return false;
    if (IOSurfaceGetPlaneCount(surface) != 0 || IOSurfaceGetBytesPerElement(surface) != 4) return false;
    size_t width = IOSurfaceGetWidth(surface);
    size_t height = IOSurfaceGetHeight(surface);
    size_t bytesPerRow = IOSurfaceGetBytesPerRow(surface);
    size_t length;
    if (width == 0 || height == 0 || width > bytesPerRow / 4 || __builtin_mul_overflow(bytesPerRow, height, &length) || length > IOSurfaceGetAllocSize(surface)) return false;
    void *base = IOSurfaceGetBaseAddress(surface);
    if (base == NULL) return false;
    vImage_Buffer buffer = { .data = base, .height = height, .width = width, .rowBytes = bytesPerRow };
    return vImageMatrixMultiply_ARGB8888(&buffer, &buffer, coefficients, divisor, NULL, NULL, kvImageNoFlags) == kvImageNoError;
}
