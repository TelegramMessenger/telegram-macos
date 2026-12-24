#define _GNU_SOURCE
#include "DuckMemory.h"
#include <sys/mman.h>

int duck_memory_create(void) {
#if defined(__linux__)
    return memfd_create("duck", MFD_CLOEXEC | MFD_ALLOW_SEALING);
#else
    return -1;
#endif
}
