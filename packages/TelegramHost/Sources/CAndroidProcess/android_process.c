#include "android_process.h"

#ifdef __ANDROID__
#include <stdbool.h>
#include <string.h>
#include <unistd.h>

const char **_CFGetProcessPath(void);
const char **_CFGetProgname(void);

static pid_t program_thread;

void set_program_path(const char *path, const char *name) {
    *_CFGetProcessPath() = strdup(path);
    *_CFGetProgname() = strdup(name);
}

__attribute__((constructor)) static void remember_program_thread(void) {
    program_thread = gettid();
}

__attribute__((visibility("default"))) bool _CFIsMainThread(void) {
    return program_thread == 0 || program_thread == gettid();
}
#endif
