#include "SvgPlayback.h"
#include <math.h>
#include <string.h>

static uint32_t word(const uint8_t *p) {
    return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static bool scalar(const uint8_t *p, float *value) {
    uint32_t bits = word(p);
    memcpy(value, &bits, sizeof(bits));
    return isfinite(*value);
}

bool SvgReadCanvas(const uint8_t *bytes, size_t count, SvgPlayback *playback) {
    if (!bytes || !playback || count < 8) return false;
    uint32_t width = word(bytes), height = word(bytes + 4);
    if (!width || !height || width > INT32_MAX || height > INT32_MAX) return false;
    *playback = (SvgPlayback){(int32_t)width, (int32_t)height, 8};
    return true;
}

bool SvgReadCommand(const uint8_t *bytes, size_t count, SvgPlayback *playback, SvgCommand *command) {
    if (!bytes || !playback || !command || playback->offset < 8 || playback->offset >= count) return false;
    size_t start = playback->offset;
    SvgCommand next = {.operation = bytes[start]};
    const uint8_t *p = bytes + start + 1;
    size_t remaining = count - start - 1;
    size_t length = 0;
    switch (next.operation) {
        case SvgFillStyle:
            length = 1;
            if (remaining < length) return false;
            next.opacity = p[0];
            break;
        case SvgStrokeStyle:
            length = 11;
            if (remaining < length || p[9] > 2 || p[10] > 2) return false;
            if (!scalar(p + 1, &next.miterLimit) || !scalar(p + 5, &next.lineWidth)) return false;
            next.opacity = p[0];
            next.cap = p[9];
            next.join = p[10];
            break;
        case SvgMove:
        case SvgLine:
        case SvgCurve:
            length = next.operation == SvgCurve ? 24 : 8;
            if (remaining < length || !scalar(p, &next.x1) || !scalar(p + 4, &next.y1)) return false;
            if (next.operation == SvgCurve && (!scalar(p + 8, &next.x2) || !scalar(p + 12, &next.y2) ||
                    !scalar(p + 16, &next.x3) || !scalar(p + 20, &next.y3))) return false;
            break;
        case SvgBeginPath:
        case SvgClose:
        case SvgEvenOddFill:
        case SvgFill:
        case SvgStroke:
            break;
        default:
            return false;
    }
    *command = next;
    playback->offset = start + 1 + length;
    return true;
}
