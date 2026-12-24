#include "MurMurHashC.h"

#include <string.h>

static uint32_t rotate(uint32_t value, int count) {
    return (value << count) | (value >> (32 - count));
}

int32_t murMurHashBytes32(const uint8_t *bytes, int32_t length) {
    uint32_t hash = (uint32_t)-137723950;
    int32_t blocks = length / 4;
    for (int32_t index = 0; index < blocks; index++) {
        uint32_t k;
        memcpy(&k, bytes + index * 4, 4);
        k = rotate(k * 0xcc9e2d51u, 15) * 0x1b873593u;
        hash = rotate(hash ^ k, 13) * 5 + 0xe6546b64u;
    }
    const uint8_t *tail = bytes + blocks * 4;
    uint32_t k = 0;
    switch (length & 3) {
        case 3:
            k ^= (uint32_t)tail[2] << 16;
        case 2:
            k ^= (uint32_t)tail[1] << 8;
        case 1:
            k ^= tail[0];
            hash ^= rotate(k * 0xcc9e2d51u, 15) * 0x1b873593u;
    }
    hash ^= (uint32_t)length;
    hash = (hash ^ (hash >> 16)) * 0x85ebca6bu;
    hash = (hash ^ (hash >> 13)) * 0xc2b2ae35u;
    return (int32_t)(hash ^ (hash >> 16));
}

int32_t murMurHashString32(const char *s) {
    return murMurHashBytes32((const uint8_t *)s, (int32_t)strlen(s));
}
