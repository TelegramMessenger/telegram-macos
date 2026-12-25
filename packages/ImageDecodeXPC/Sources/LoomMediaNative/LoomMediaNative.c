#include "LoomMediaNative.h"
#include "loom_media.h"

bool loom_picture_read(const uint8_t *bytes, size_t count, uint8_t *rgba, size_t capacity, uint32_t *width, uint32_t *height) {
    LoomMedia picture = loom_media_open_bytes((LoomMediaBytes){ bytes, count });
    *width = loom_media_width(picture);
    *height = loom_media_height(picture);
    size_t size = (size_t)*width * *height * 4;
    bool isRead = size <= capacity && loom_media_frame_at(picture, 0, (LoomMediaBuffer){ rgba, size });
    loom_media_close(picture);
    return isRead;
}
