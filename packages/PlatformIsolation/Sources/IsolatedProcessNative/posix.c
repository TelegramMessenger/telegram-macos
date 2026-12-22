#ifdef __linux__
#include "IsolatedProcessNative.h"
#include <errno.h>
#include <sys/socket.h>
#include <unistd.h>

int64_t isolated_process_read(isolated_process process, uint8_t *bytes, int64_t count) {
    for (;;) {
        ssize_t received = read((int)process.input, bytes, (size_t)count);
        if (received >= 0 || errno != EINTR) return received;
    }
}

int32_t isolated_process_write(isolated_process process, const uint8_t *bytes, int64_t count) {
    while (count > 0) {
        ssize_t sent = process.process == getpid() ? write((int)process.output, bytes, (size_t)count)
                                                   : send((int)process.output, bytes, (size_t)count, MSG_NOSIGNAL);
        if (sent < 0 && errno == EINTR) continue;
        if (sent <= 0) return -1;
        bytes += sent;
        count -= sent;
    }
    return 0;
}

void isolated_process_exit(int32_t status) { _exit(status); }
#endif
