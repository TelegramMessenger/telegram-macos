#include "FastBlur.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static inline __attribute__((always_inline)) uint32_t load(const uint8_t *p) {
    uint32_t pixel;
    memcpy(&pixel, p, sizeof(pixel));
    return pixel;
}

static inline __attribute__((always_inline)) void blur_row(
    const uint8_t *row,
    uint64_t *line,
    uint64_t *out,
    const int w,
    const int radius,
    const int r1,
    const int shift,
    const uint64_t init_weight,
    const uint64_t neg_radius
) {
    for (int x = 0; x < w; x++) {
        uint32_t pixel = load(row + (size_t)x * 4);
        line[x] = (pixel & 0xFF) | ((uint64_t)(pixel & 0xFF00) << 8) | ((uint64_t)(pixel & 0xFF0000) << 16);
    }
    uint64_t first = line[0], last = line[w - 1];
    for (int i = 1; i <= r1; i++) {
        line[-i] = first;
        line[w - 1 + i] = last;
    }
    uint64_t step = neg_radius * first, sum = first * init_weight;
    for (int i = 1; i <= radius; i++) {
        sum += line[i] * (uint64_t)(r1 - i);
        step += line[i];
    }
    for (int x = 0; x < w; x++) {
        out[x] = (sum >> shift) & 0x00FF00FF00FF00FFULL;
        step += line[x - r1] - 2 * line[x] + line[x + r1];
        sum += step;
    }
}

static inline __attribute__((always_inline)) void tent_blur(const int w, const int h, const int stride, uint8_t *pix, const int radius, const int shift) {
    const int r1 = radius + 1;
    if (!pix || w <= 0 || h <= 0 || stride / 4 < w || radius * 2 + 1 >= w || radius * 2 + 1 >= h) {
        return;
    }
    if ((size_t)h > SIZE_MAX / (size_t)stride) {
        return;
    }
    const size_t ring_rows = (size_t)(2 * r1 + 1);
    const size_t total_slots = ring_rows + 3;
    const size_t extra = (size_t)r1 * 2;
    if ((size_t)w > (SIZE_MAX / sizeof(uint64_t) - extra) / total_slots) {
        return;
    }
    uint64_t *buf = malloc((total_slots * (size_t)w + extra) * sizeof(uint64_t));
    if (!buf) {
        return;
    }
    uint64_t *ring = buf;
    uint64_t *steps = ring + ring_rows * (size_t)w;
    uint64_t *sums = steps + (size_t)w;
    uint64_t *line = sums + (size_t)w + r1;
    const uint64_t init_weight = (uint64_t)((r1 * (r1 + 1)) >> 1);
    const uint64_t neg_radius = -(uint64_t)radius;

    blur_row(pix, line, ring, w, radius, r1, shift, init_weight, neg_radius);
    for (int x = 0; x < w; x++) {
        uint64_t v = ring[x];
        steps[x] = neg_radius * v;
        sums[x] = v * init_weight;
    }
    for (int i = 1; i <= radius; i++) {
        uint64_t *slot = ring + (size_t)i * (size_t)w;
        blur_row(pix + (size_t)i * (size_t)stride, line, slot, w, radius, r1, shift, init_weight, neg_radius);
        uint64_t weight = (uint64_t)(r1 - i);
        for (int x = 0; x < w; x++) {
            uint64_t v = slot[x];
            sums[x] += v * weight;
            steps[x] += v;
        }
    }
    int computed = radius;
    for (int y = 0; y < h; y++) {
        int next_y = y + r1 < h ? y + r1 : h - 1;
        while (computed < next_y) {
            computed++;
            uint64_t *slot = ring + ((size_t)computed % ring_rows) * (size_t)w;
            blur_row(pix + (size_t)computed * (size_t)stride, line, slot, w, radius, r1, shift, init_weight, neg_radius);
        }
        int prev_y = y < r1 ? 0 : y - r1;
        const uint64_t *row_prev = ring + ((size_t)prev_y % ring_rows) * (size_t)w;
        const uint64_t *row_cur = ring + ((size_t)y % ring_rows) * (size_t)w;
        const uint64_t *row_next = ring + ((size_t)next_y % ring_rows) * (size_t)w;
        uint8_t *out = pix + (size_t)y * (size_t)stride;
        for (int x = 0; x < w; x++) {
            uint64_t color = sums[x] >> shift;
            uint8_t *p = out + (size_t)x * 4;
            p[0] = (uint8_t)color;
            p[1] = (uint8_t)(color >> 16);
            p[2] = (uint8_t)(color >> 32);
            uint64_t st = steps[x] + row_prev[x] - 2 * row_cur[x] + row_next[x];
            steps[x] = st;
            sums[x] += st;
        }
    }
    free(buf);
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
