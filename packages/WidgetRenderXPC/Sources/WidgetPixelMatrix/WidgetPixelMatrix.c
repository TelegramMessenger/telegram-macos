#include "WidgetPixelMatrix.h"

static inline uint8_t channel(int32_t value) {
    if (value <= 0) return 0;
    int32_t rounded = (value + WRWidgetMatrixDivisor / 2) / WRWidgetMatrixDivisor;
    return rounded < 255 ? (uint8_t)rounded : 255;
}

bool WRApplyWidgetPixelMatrix(uint8_t *bytes, size_t length, size_t width, size_t height,
                              size_t rowBytes, const int16_t *coefficients, size_t count) {
    if (!bytes || !coefficients || count != 16 || !width || !height ||
        width > rowBytes / 4 || height > length / rowBytes) return false;
    int32_t matrix[16];
    for (size_t i = 0; i < 16; ++i) matrix[i] = coefficients[i];
    for (size_t y = 0; y < height; ++y) {
        uint8_t *pixel = bytes + y * rowBytes;
        for (size_t x = 0; x < width; ++x, pixel += 4) {
            const int32_t b = pixel[0], g = pixel[1], r = pixel[2], a = pixel[3];
            for (size_t i = 0; i < 4; ++i) {
                pixel[i] = channel(b * matrix[i] + g * matrix[4 + i] + r * matrix[8 + i] + a * matrix[12 + i]);
            }
        }
    }
    return true;
}
