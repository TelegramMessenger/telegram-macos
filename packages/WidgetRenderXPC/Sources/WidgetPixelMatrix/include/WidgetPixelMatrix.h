#ifndef WR_PIXEL_MATRIX_H
#define WR_PIXEL_MATRIX_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum { WRWidgetMatrixDivisor = 1024 };
bool WRApplyWidgetPixelMatrix(uint8_t *bytes, size_t length, size_t width, size_t height,
                              size_t rowBytes, const int16_t *coefficients, size_t count);
#endif
