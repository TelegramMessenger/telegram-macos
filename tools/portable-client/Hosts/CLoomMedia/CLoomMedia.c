#include "CLoomMedia.h"

typedef struct { const uint8_t *ptr; size_t len; } LoomMediaBytes;
typedef struct { uint8_t *ptr; size_t len; } LoomMediaBuffer;

uint64_t loom_media_open_bytes(LoomMediaBytes data);
bool loom_media_frame_at(uint64_t media, double seconds, LoomMediaBuffer rgba);
size_t loom_media_photo(LoomMediaBytes data, uint32_t edge, uint32_t *width, uint32_t *height, LoomMediaBuffer jpeg);

uint64_t client_media_open(const uint8_t *bytes, size_t count) {
    return loom_media_open_bytes((LoomMediaBytes){ bytes, count });
}

bool client_media_frame(uint64_t media, double seconds, uint8_t *rgba, size_t count) {
    return loom_media_frame_at(media, seconds, (LoomMediaBuffer){ rgba, count });
}

size_t client_media_photo(const uint8_t *bytes, size_t count, uint32_t edge, uint32_t *width, uint32_t *height, uint8_t *jpeg, size_t capacity) {
    return loom_media_photo((LoomMediaBytes){ bytes, count }, edge, width, height, (LoomMediaBuffer){ jpeg, capacity });
}
