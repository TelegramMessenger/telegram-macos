#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum {
    SvgFillStyle = 1, SvgStrokeStyle, SvgBeginPath, SvgMove, SvgLine,
    SvgCurve, SvgClose, SvgEvenOddFill, SvgFill, SvgStroke
} SvgOperation;

typedef struct {
    SvgOperation operation;
    uint8_t opacity, cap, join;
    float miterLimit, lineWidth;
    float x1, y1, x2, y2, x3, y3;
} SvgCommand;

typedef struct {
    int32_t width, height;
    size_t offset;
} SvgPlayback;

bool SvgReadCanvas(const uint8_t *bytes, size_t count, SvgPlayback *playback);
bool SvgReadCommand(const uint8_t *bytes, size_t count, SvgPlayback *playback, SvgCommand *command);
