#include "android_process.h"

#ifdef __ANDROID__
#include <stdbool.h>
#include <jni.h>
extern void Java_org_telegram_platform_isolated_IsolatedServiceConnection_attach(JNIEnv *, jclass);
extern bool telegram_android_bind_media(void (*)(JNIEnv *, jclass));
bool telegram_android_install_media(void) {
    return telegram_android_bind_media(Java_org_telegram_platform_isolated_IsolatedServiceConnection_attach);
}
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
