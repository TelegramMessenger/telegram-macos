#include "PortablePOSIX.h"
#include <errno.h>
#include <stdlib.h>

int32_t posix_truncate(const char *path, int64_t size) {
    int32_t fd = posix_open(path, POSIX_O_WRONLY, 0);
    if (fd < 0) {
        return -1;
    }
    int32_t result = posix_ftruncate(fd, size);
    portable_close(fd);
    return result;
}

int32_t posix_copy_contents(int32_t source, int32_t destination) {
    enum { chunk_size = 65536 };
    char *data = malloc(chunk_size);
    if (data == NULL) {
        errno = ENOMEM;
        return -1;
    }
    int64_t offset = 0;
    int32_t result = 0;
    while (1) {
        intptr_t count = posix_pread(source, data, chunk_size, offset);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            result = (int32_t)count;
            break;
        }
        for (intptr_t written = 0; written < count;) {
            intptr_t step = posix_pwrite(destination, data + written, count - written, offset + written);
            if (step < 0 && errno == EINTR) {
                continue;
            }
            if (step <= 0) {
                result = -1;
                break;
            }
            written += step;
        }
        if (result < 0) {
            break;
        }
        offset += count;
    }
    free(data);
    return result;
}
