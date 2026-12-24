#include "MediaDecodeTransport.h"
#include <errno.h>
#include <stdlib.h>
#include <unistd.h>

int64_t MDSurfacePlaneOffset(IOSurfaceRef surface, size_t plane) {
    uintptr_t base = (uintptr_t)IOSurfaceGetBaseAddress(surface);
    uintptr_t address = (uintptr_t)IOSurfaceGetBaseAddressOfPlane(surface, plane);
    size_t size = IOSurfaceGetAllocSize(surface);
    if (!base || address < base || address - base >= size || size > INT64_MAX) return -1;
    return (int64_t)(address - base);
}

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
