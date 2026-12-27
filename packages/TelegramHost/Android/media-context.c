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

// The application thread calls this only after Loom loads libTelegram normally.
// Register the existing PlatformIsolation method; there is no second transport.
__attribute__((visibility("default"))) bool telegram_android_bind_media(void (*attach)(JNIEnv *, jclass)) {
    JavaVM *vm = atomic_load_explicit(&ready_vm, memory_order_acquire);
    JNIEnv *env = NULL;
    if (!vm) return false;
    jint status = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6);
    bool attached = status == JNI_EDETACHED;
    if ((attached && (*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) || (!attached && status != JNI_OK)) return false;
    JNINativeMethod method = { "attach", "()V", (void *)attach };
    jmethodID install = (*env)->GetStaticMethodID(env, connection, "install", "(Landroid/content/Context;)V");
    bool ok = install && (*env)->RegisterNatives(env, connection, &method, 1) == JNI_OK;
    if (ok) (*env)->CallStaticVoidMethod(env, connection, install, application);
    if ((*env)->ExceptionCheck(env)) { (*env)->ExceptionClear(env); ok = false; }
    if (attached) (*vm)->DetachCurrentThread(vm);
    return ok;
}
