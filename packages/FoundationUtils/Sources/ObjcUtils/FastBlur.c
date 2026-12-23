#include "FastBlur.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static inline __attribute__((always_inline)) uint32_t load(const uint8_t *p) {
    uint32_t pixel;
    memcpy(&pixel, p, sizeof(pixel));
    return pixel;
}

static inline __attribute__((always_inline)) void tent_blur(const int w, const int h, const int stride, uint8_t *pix, const int radius, const int shift) {
    const int r1 = radius + 1;
    if (radius * 2 + 1 >= w || radius * 2 + 1 >= h) {
        return;
    }
    uint64_t *rgb = malloc(((size_t)w * h + w + r1 * 2) * sizeof(uint64_t));
    if (!rgb) {
        return;
    }
    uint64_t *line = rgb + (size_t)w * h + r1;

    for (int y = 0; y < h; y++) {
        const uint8_t *row = pix + (size_t)y * stride;
        uint64_t *out = rgb + (size_t)y * w;
        for (int x = 0; x < w; x++) {
            uint32_t pixel = load(row + x * 4);
            line[x] = (pixel & 0xFF) | (pixel & 0xFF00) << 8 | (uint64_t)(pixel & 0xFF0000) << 16;
        }
        for (int i = 1; i <= r1; i++) {
            line[-i] = line[0];
            line[w - 1 + i] = line[w - 1];
        }
        uint64_t step = -(uint64_t)radius * line[0], sum = line[0] * ((r1 * (r1 + 1)) >> 1);
        for (int i = 1; i <= radius; i++) {
            sum += line[i] * (r1 - i);
            step += line[i];
        }
        for (int x = 0; x < w; x++) {
            out[x] = (sum >> shift) & 0x00FF00FF00FF00FF;
            step += line[x - r1] - 2 * line[x] + line[x + r1];
            sum += step;
        }
    }

    for (int x = 0; x < w; x++) {
        const uint64_t *column = rgb + x;
        uint64_t step = -(uint64_t)radius * column[0], sum = column[0] * ((r1 * (r1 + 1)) >> 1);
        for (int i = 1; i <= radius; i++) {
            sum += column[(size_t)i * w] * (r1 - i);
            step += column[(size_t)i * w];
        }
        uint8_t *out = pix + x * 4;
        for (int y = 0; y < h; y++, out += stride) {
            uint64_t color = sum >> shift;
            out[0] = (uint8_t)color;
            out[1] = (uint8_t)(color >> 16);
            out[2] = (uint8_t)(color >> 32);
            step += column[(size_t)(y < r1 ? 0 : y - r1) * w] - 2 * column[(size_t)y * w] + column[(size_t)(y < h - r1 ? y + r1 : h - 1) * w];
            sum += step;
        }
    }
    free(rgb);
}

void telegramFastBlur(int imageWidth, int imageHeight, int imageStride, void *pixels) {
    tent_blur(imageWidth, imageHeight, imageStride, pixels, 3, 4);
}

void telegramFastBlurMore(int imageWidth, int imageHeight, int imageStride, void *pixels) {
    tent_blur(imageWidth, imageHeight, imageStride, pixels, 7, 6);
}

static inline __attribute__((always_inline)) uint64_t channels(const uint8_t *p) {
    uint32_t pixel = load(p);
    return (pixel & 0x00FF00FF) | (uint64_t)(pixel & 0xFF00FF00) << 24;
}

void stickerThumbnailAlphaBlur(int imageWidth, int imageHeight, int imageStride, void *pixels) {
    if (!pixels || imageWidth <= 0 || imageHeight <= 0 || imageStride / 4 < imageWidth ||
        (size_t)imageHeight > SIZE_MAX / (size_t)imageStride) {
        return;
    }
    const uint64_t pair = 0x0000FFFF0000FFFF, bytes = 0x000000FF000000FF;
    uint64_t *above = malloc((size_t)imageWidth * sizeof(uint64_t));
    if (!above) {
        return;
    }
    for (int x = 0; x < imageWidth; x++) {
        above[x] = channels((const uint8_t *)pixels + (size_t)x * 4);
    }
    for (int y = 0; y < imageHeight; y++) {
        uint8_t *row = (uint8_t *)pixels + (size_t)y * imageStride;
        const uint8_t *below = y + 1 < imageHeight ? row + imageStride : row;
        uint64_t current = channels(row), center = above[0] + current + channels(below), left = center;
        for (int x = 0; x < imageWidth; x++) {
            uint64_t next = 0, right = center;
            if (x + 1 < imageWidth) {
                size_t offset = ((size_t)x + 1) * 4;
                next = channels(row + offset);
                right = above[x + 1] + next + channels(below + offset);
            }
            uint64_t sum = left + center + right + 0x0004000400040004;
            uint64_t ninth = (((sum & pair) * 7282 >> 16) & bytes) | (((sum >> 16 & pair) * 7282 >> 16) & bytes) << 16;
            uint32_t pixel = (uint32_t)ninth | (uint32_t)(ninth >> 24);
            memcpy(row + (size_t)x * 4, &pixel, sizeof(pixel));
            above[x] = current;
            current = next;
            left = center;
            center = right;
        }
    }
    free(above);
}
