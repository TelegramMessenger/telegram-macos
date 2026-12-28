// Keep Java references only. Loading the Swift client from Application.onCreate
// would bind CoreFoundation's program thread to the main Looper instead of Loom.
#include <jni.h>
#include <stdatomic.h>
#include <stdbool.h>

static _Atomic(JavaVM *) ready_vm;
static jobject application;
static jclass connection;

JNIEXPORT void JNICALL Java_org_telegram_loom_android_MediaApplication_remember(JNIEnv *env, jobject app, jclass service) {
    JavaVM *vm = NULL;
    if (atomic_load(&ready_vm) || (*env)->GetJavaVM(env, &vm) != JNI_OK) return;
    application = (*env)->NewGlobalRef(env, app);
    if (!application) return;
    connection = (*env)->NewGlobalRef(env, service);
    if (!connection) { (*env)->DeleteGlobalRef(env, application); return; }
    atomic_store_explicit(&ready_vm, vm, memory_order_release);
}

static JNIEnv *environment(JavaVM **detach) {
    JavaVM *vm = atomic_load_explicit(&ready_vm, memory_order_acquire);
    JNIEnv *env = NULL;
    if (!vm) return NULL;
    jint status = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6);
    if (status == JNI_OK) return env;
    if (status != JNI_EDETACHED || (*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) return NULL;
    *detach = vm;
    return env;
}

// The application thread calls this only after Loom loads libTelegram normally.
// Register the existing PlatformIsolation method; there is no second transport.
__attribute__((visibility("default"))) bool telegram_android_bind_media(void (*attach)(JNIEnv *, jclass)) {
    JavaVM *detach = NULL;
    JNIEnv *env = environment(&detach);
    if (!env) return false;
    JNINativeMethod method = { "attach", "()V", (void *)attach };
    jmethodID install = (*env)->GetStaticMethodID(env, connection, "install", "(Landroid/content/Context;)V");
    bool ok = install && (*env)->RegisterNatives(env, connection, &method, 1) == JNI_OK;
    if (ok) (*env)->CallStaticVoidMethod(env, connection, install, application);
    if ((*env)->ExceptionCheck(env)) { (*env)->ExceptionClear(env); ok = false; }
    if (detach) (*detach)->DetachCurrentThread(detach);
    return ok;
}

__attribute__((visibility("default"))) int telegram_android_pick_files(const char *folder, const char *types, bool multiple) {
    JavaVM *detach = NULL;
    JNIEnv *env = environment(&detach);
    if (!env) return -1;
    int count = -1;
    if ((*env)->PushLocalFrame(env, 3) == JNI_OK) {
        jclass cls = (*env)->GetObjectClass(env, application);
        jmethodID pick = cls ? (*env)->GetMethodID(env, cls, "pickFiles", "(Ljava/lang/String;Ljava/lang/String;Z)I") : NULL;
        jstring path = pick ? (*env)->NewStringUTF(env, folder) : NULL;
        jstring filter = path ? (*env)->NewStringUTF(env, types) : NULL;
        if (filter) count = (*env)->CallIntMethod(env, application, pick, path, filter, multiple);
        (*env)->PopLocalFrame(env, NULL);
    }
    if ((*env)->ExceptionCheck(env)) { (*env)->ExceptionClear(env); count = -1; }
    if (detach) (*detach)->DetachCurrentThread(detach);
    return count;
}
