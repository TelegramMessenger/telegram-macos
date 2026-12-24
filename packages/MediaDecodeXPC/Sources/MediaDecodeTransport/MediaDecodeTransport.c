#include "MediaDecodeTransport.h"
#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <unistd.h>

CFDataRef MDFileCopyBytes(int descriptor, size_t count) {
    if (descriptor < 0 || count == 0 || count > LONG_MAX) return NULL;
    uint8_t *bytes = malloc(count);
    if (!bytes) return NULL;
    size_t offset = 0;
    while (offset < count) {
        ssize_t received = pread(descriptor, bytes + offset, count - offset, (off_t)offset);
        if (received < 0 && errno == EINTR) continue;
        if (received <= 0 || (size_t)received > count - offset) {
            free(bytes);
            return NULL;
        }
        offset += (size_t)received;
    }
    return MDDataCreateTakingBytes(bytes, count);
}
