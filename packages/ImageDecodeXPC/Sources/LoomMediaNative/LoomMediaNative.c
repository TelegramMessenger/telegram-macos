#include "LoomMediaNative.h"
#include "loom_media.h"

bool loom_picture_decode(const uint8_t *bytes, size_t count, uint8_t *rgba, size_t capacity, uint32_t *width, uint32_t *height) {
    LoomMedia picture = loom_media_open_bytes((LoomMediaBytes){ bytes, count });
    *width = loom_media_width(picture);
    *height = loom_media_height(picture);
    size_t size = (size_t)*width * *height * 4;
    bool isRead = size <= capacity && loom_media_frame_at(picture, 0, (LoomMediaBuffer){ rgba, size });
    loom_media_close(picture);
    return isRead;
}

bool loom_picture_shrink(const uint8_t *rgba, size_t count, uint32_t width, uint32_t height, uint8_t *out, size_t capacity, uint32_t columns, uint32_t rows) {
    return loom_media_shrink((LoomMediaBytes){ rgba, count }, width, height, (LoomMediaBuffer){ out, capacity }, columns, rows);
}

uint64_t loom_animation_open(const uint8_t *bytes, size_t count, uint32_t *frames) {
    LoomMedia animation = loom_media_open_bytes((LoomMediaBytes){ bytes, count });
    *frames = loom_media_frame_count(animation);
    return animation;
}

double loom_animation_start(uint64_t animation, uint32_t frame) {
    return frame < loom_media_frame_count(animation) ? loom_media_frame_start(animation, frame) : loom_media_duration(animation);
}

bool loom_animation_read(uint64_t animation, uint32_t frame, uint8_t *rgba, size_t capacity) {
    size_t size = (size_t)loom_media_width(animation) * loom_media_height(animation) * 4;
    return frame < loom_media_frame_count(animation) && size == capacity
        && loom_media_frame_at(animation, loom_media_frame_start(animation, frame), (LoomMediaBuffer){ rgba, size });
}

void loom_animation_close(uint64_t animation) { loom_media_close(animation); }
