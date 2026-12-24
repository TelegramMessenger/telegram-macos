#include "../../packages/FoundationUtils/Sources/FastBlur/include/FastBlur.h"
#include <assert.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static int clamp(int value, int length) {
    return value < 0 ? 0 : value >= length ? length - 1 : value;
}

static void checkBlur(int width, int height, int padding) {
    const int stride = width * 4 + padding;
    const size_t size = (size_t)height * stride;
    uint8_t *source = malloc(size);
    uint8_t *result = malloc(size);
    assert(source && result);
    for (size_t i = 0; i < size; i++) {
        source[i] = (uint8_t)(i * 73 + i / 11 + 19);
    }
    memcpy(result, source, size);
    stickerThumbnailAlphaBlur(width, height, stride, result);
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            for (int c = 0; c < 4; c++) {
                int sum = 0;
                for (int dy = -1; dy <= 1; dy++) {
                    for (int dx = -1; dx <= 1; dx++) {
                        sum += source[clamp(y + dy, height) * stride + clamp(x + dx, width) * 4 + c];
                    }
                }
                assert(result[y * stride + x * 4 + c] == (sum + 4) / 9);
            }
        }
        const int end = y * stride + width * 4;
        assert(memcmp(result + end, source + end, padding) == 0);
    }
    free(result);
    free(source);
}

int main(void) {
    checkBlur(1, 1, 0);
    checkBlur(1, 7, 3);
    checkBlur(5, 1, 0);
    checkBlur(2, 2, 4);
    checkBlur(17, 11, 0);
    checkBlur(170, 170, 24);

    uint8_t thumbnail[3][3][4] = {0};
    thumbnail[1][1][3] = 255;
    stickerThumbnailAlphaBlur(3, 3, 12, thumbnail);
    for (int y = 0; y < 3; y++) {
        for (int x = 0; x < 3; x++) {
            assert(memcmp(thumbnail[y][x], (uint8_t[]){0, 0, 0, 28}, 4) == 0);
        }
    }

    uint8_t pixel[] = {7, 19, 255, 0};
    stickerThumbnailAlphaBlur(1, 1, 4, NULL);
    stickerThumbnailAlphaBlur(0, 1, 4, pixel);
    stickerThumbnailAlphaBlur(1, 0, 4, pixel);
    stickerThumbnailAlphaBlur(2, 1, 4, pixel);
    stickerThumbnailAlphaBlur(1, 1, 0, pixel);
    assert(memcmp(pixel, (uint8_t[]){7, 19, 255, 0}, sizeof(pixel)) == 0);
    return 0;
}
