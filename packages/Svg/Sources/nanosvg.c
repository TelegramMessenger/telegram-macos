#include <float.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
#include <stdlib.h>
#include <stdbool.h>
#include <stdint.h>

static _Thread_local size_t SvgNativeRemaining = SIZE_MAX;
static _Thread_local bool SvgNativeExceeded = false;

void SvgSetNativeAllocationLimit(size_t bytes) {
    SvgNativeRemaining = bytes == 0 ? SIZE_MAX : bytes;
    SvgNativeExceeded = false;
}

bool SvgNativeAllocationLimitExceeded(void) {
    return SvgNativeExceeded;
}

static void *SvgLimitedMalloc(size_t bytes) {
    if (bytes > SvgNativeRemaining) { SvgNativeExceeded = true; return NULL; }
    if (SvgNativeRemaining != SIZE_MAX) SvgNativeRemaining -= bytes;
    return malloc(bytes);
}

static void *SvgLimitedRealloc(void *pointer, size_t bytes) {
    if (bytes > SvgNativeRemaining) { SvgNativeExceeded = true; return NULL; }
    if (SvgNativeRemaining != SIZE_MAX) SvgNativeRemaining -= bytes;
    return realloc(pointer, bytes);
}

#define malloc SvgLimitedMalloc
#define realloc SvgLimitedRealloc
#define NANOSVG_IMPLEMENTATION
#include "nanosvg.h"
