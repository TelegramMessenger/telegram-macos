#define _GNU_SOURCE
#include "DuckMemory.h"
#include <sys/mman.h>

int duck_memory_create(void) {
    return memfd_create("duck", MFD_CLOEXEC | MFD_ALLOW_SEALING);
}
