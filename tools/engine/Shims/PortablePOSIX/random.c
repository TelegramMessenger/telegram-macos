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
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <bcrypt.h>

static bool fill(uint8_t *data, size_t count) {
    while (count > 0) {
        ULONG part = count > MAXLONG ? MAXLONG : (ULONG)count;
        if (BCryptGenRandom(NULL, data, part, BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0) {
            return false;
        }
        data += part;
        count -= part;
    }
    return true;
}
#endif

#if !defined(__ANDROID__) && (!defined(__GLIBC__) || __GLIBC__ * 100 + __GLIBC_MINOR__ < 236)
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
