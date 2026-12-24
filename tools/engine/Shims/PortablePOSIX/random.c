#include "PortablePOSIX.h"

#ifndef __APPLE__
#include <stdlib.h>

#ifdef __linux__
#include <errno.h>
#include <sys/random.h>

static bool fill(uint8_t *data, size_t count) {
    while (count > 0) {
        ssize_t filled = getrandom(data, count, 0);
        if (filled < 0 && errno != EINTR) {
            return false;
        }
        if (filled > 0) {
            data += filled;
            count -= (size_t)filled;
        }
    }
    return true;
}
#else
extern bool pc_random(uint8_t *data, size_t count);

static bool fill(uint8_t *data, size_t count) {
    return pc_random(data, count);
}
#endif

#if !defined(__GLIBC__) || __GLIBC__ * 100 + __GLIBC_MINOR__ < 236
void arc4random_buf(void *data, intptr_t count) {
    if (!fill(data, (size_t)count)) {
        abort();
    }
}

uint32_t arc4random(void) {
    uint32_t value;
    arc4random_buf(&value, sizeof(value));
    return value;
}

uint32_t arc4random_uniform(uint32_t bound) {
    if (bound < 2) {
        return 0;
    }
    uint32_t minimum = -bound % bound;
    uint32_t value;
    do {
        value = arc4random();
    } while (value < minimum);
    return value % bound;
}
#endif

int32_t SecRandomCopyBytes(SecRandomRef source, intptr_t count, void *data) {
    (void)source;
    return fill(data, (size_t)count) ? 0 : -1;
}
#endif
