#pragma once

typedef struct __CVBuffer *CVPixelBufferRef;

inline CVPixelBufferRef CVPixelBufferRetain(CVPixelBufferRef pixels) { return pixels; }
inline void CVPixelBufferRelease(CVPixelBufferRef) {}
