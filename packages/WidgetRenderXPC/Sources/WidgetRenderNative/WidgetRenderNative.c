#include "WidgetRenderNative.h"
#if defined(__APPLE__)
#include <Accelerate/Accelerate.h>
#endif

bool WRPixelsApplyColorMatrix(uint8_t *pixels, size_t length, size_t width, size_t height, size_t bytesPerRow, const int16_t *coefficients, size_t coefficientCount, int32_t divisor) {
    if (pixels == NULL || coefficients == NULL || coefficientCount != 16 || divisor <= 0) return false;
    size_t used;
    if (width == 0 || height == 0 || width > bytesPerRow / 4 || __builtin_mul_overflow(bytesPerRow, height, &used) || used > length) return false;
    int32_t half = divisor / 2;
    for (size_t row = 0; row < height; row++) {
        uint8_t *pixel = pixels + row * bytesPerRow;
        for (size_t column = 0; column < width; column++, pixel += 4) {
            int32_t source[4] = { pixel[0], pixel[1], pixel[2], pixel[3] };
            for (size_t destination = 0; destination < 4; destination++) {
                int32_t sum = half;
                for (size_t channel = 0; channel < 4; channel++) sum += source[channel] * coefficients[channel * 4 + destination];
                int32_t value = sum < 0 ? 0 : sum / divisor;
                pixel[destination] = value > 255 ? 255 : (uint8_t)value;
            }
        }
    }
    return true;
}

#if defined(__APPLE__)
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
#endif
