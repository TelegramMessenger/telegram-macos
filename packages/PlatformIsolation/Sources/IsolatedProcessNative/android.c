#ifdef __ANDROID__
#include "IsolatedProcessNative.h"
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <unistd.h>

enum { user_range = 100000, first_isolated = 90000 };
static const rlim_t memory_limit = (rlim_t)1 << 30;
static JavaVM *machine;
static jclass connection_class;
static jmethodID open_connection, end_connection, await_exit;
static int helper_channel = -1;

__attribute__((weak)) void isolated_helper_main(void);

JNIEXPORT void JNICALL Java_org_telegram_platform_isolated_IsolatedServiceConnection_attach(JNIEnv *env, jclass type) {
    if (connection_class) return;
    open_connection = (*env)->GetStaticMethodID(env, type, "open", "(Ljava/lang/String;I)Lorg/telegram/platform/isolated/IsolatedServiceConnection;");
    end_connection = open_connection ? (*env)->GetMethodID(env, type, "end", "()V") : NULL;
    await_exit = end_connection ? (*env)->GetMethodID(env, type, "awaitExit", "()V") : NULL;
    if (await_exit && (*env)->GetJavaVM(env, &machine) == JNI_OK) connection_class = (*env)->NewGlobalRef(env, type);
}

JNIEXPORT void JNICALL Java_org_telegram_platform_isolated_IsolatedHelperService_run(JNIEnv *env, jclass type, jint channel) {
    helper_channel = channel;
    if (isolated_helper_main) isolated_helper_main();
}

static JNIEnv *enter_machine(int *is_attached) {
    JNIEnv *env = NULL;
    *is_attached = (*machine)->GetEnv(machine, (void **)&env, JNI_VERSION_1_6) == JNI_EDETACHED;
    if (*is_attached && (*machine)->AttachCurrentThread(machine, &env, NULL) != JNI_OK) abort();
    return env;
}

static void leave_machine(JNIEnv *env, int is_attached) {
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
    if (is_attached) (*machine)->DetachCurrentThread(machine);
}

static void call(isolated_process process, jmethodID method) {
    int is_attached;
    JNIEnv *env = enter_machine(&is_attached);
    (*env)->CallVoidMethod(env, (jobject)(intptr_t)process.process, method);
    leave_machine(env, is_attached);
}

isolated_process isolated_process_launch(const char *program, int32_t cpu_seconds) {
    isolated_process process = { -1, -1, -1, -1, ENODEV };
    int channel[2], is_attached;
    if (!connection_class || socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, channel)) return process;
    JNIEnv *env = enter_machine(&is_attached);
    jstring name = (*env)->NewStringUTF(env, program);
    jobject connection = name ? (*env)->CallStaticObjectMethod(env, connection_class, open_connection, name, channel[1]) : NULL;
    if (connection && !(*env)->ExceptionCheck(env)) {
        process = (isolated_process){ (intptr_t)(*env)->NewGlobalRef(env, connection), -1, channel[0], channel[0], 0 };
    } else {
        close(channel[0]);
    }
    if (connection) (*env)->DeleteLocalRef(env, connection);
    if (name) (*env)->DeleteLocalRef(env, name);
    leave_machine(env, is_attached);
    return process;
}

int32_t isolated_process_is_contained(isolated_process process) { return 1; }

int64_t isolated_process_allow_cpu(isolated_process process, int32_t seconds) { return 0; }

int32_t isolated_process_is_over_cpu(isolated_process process, int64_t limit) { return 0; }

void isolated_process_kill(isolated_process process) {
    shutdown((int)process.input, SHUT_RDWR);
    call(process, end_connection);
}

void isolated_process_wait(isolated_process process) { call(process, await_exit); }

uint64_t isolated_process_culprit(isolated_process process) { return 0; }

void isolated_process_close(isolated_process process) {
    int is_attached;
    JNIEnv *env = enter_machine(&is_attached);
    (*env)->DeleteGlobalRef(env, (jobject)(intptr_t)process.process);
    leave_machine(env, is_attached);
    close((int)process.input);
}

static int limit_memory(void) {
    char text[4096];
    int file = open("/proc/self/status", O_RDONLY | O_CLOEXEC);
    ssize_t count = file < 0 ? -1 : read(file, text, sizeof(text) - 1);
    if (file >= 0) close(file);
    if (count <= 0) return -1;
    text[count] = 0;
    char *line = strstr(text, "\nVmSize:");
    if (!line) return -1;
    rlim_t most = (rlim_t)strtoull(line + strlen("\nVmSize:"), NULL, 10) * 1024 + memory_limit;
    struct rlimit space = { most, most }, none = { 0, 0 };
    return setrlimit(RLIMIT_AS, &space) || setrlimit(RLIMIT_CORE, &none);
}

isolated_process isolated_process_enter(void) {
    isolated_process process = { getpid(), -1, helper_channel, helper_channel, EPERM };
    if (helper_channel < 0 || getuid() % user_range < first_isolated || prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) || limit_memory()) return process;
    if (socket(AF_INET, SOCK_STREAM, 0) >= 0 || socket(AF_INET6, SOCK_DGRAM, 0) >= 0) return process;
    process.failure = 0;
    return process;
}
#endif
