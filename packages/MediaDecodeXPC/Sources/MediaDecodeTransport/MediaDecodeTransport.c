#include "MediaDecodeTransport.h"
#include <stdatomic.h>
#include <string.h>
#include <signal.h>
#include <pthread.h>
#include <stdlib.h>
#include <unistd.h>

static const size_t MDHeaderSize = 128;

size_t MDRingSize(size_t capacity) {
    if (capacity < 256 || capacity > 1024 * 1024 || (capacity & (capacity - 1)) != 0) return 0;
    return MDHeaderSize + capacity;
}

static bool MDValidRing(void *memory, size_t size, size_t capacity) {
    size_t required = MDRingSize(capacity);
    return memory && (uintptr_t)memory % _Alignof(_Atomic uint64_t) == 0 && required && size >= required;
}

bool MDRingInitialize(void *memory, size_t size, size_t capacity) {
    if (!MDValidRing(memory, size, capacity)) return false;
    atomic_init((_Atomic uint64_t *)memory, 0);
    atomic_init((_Atomic uint64_t *)((uint8_t *)memory + 64), 0);
    return atomic_is_lock_free((_Atomic uint64_t *)memory);
}

size_t MDRingWrite(void *memory, size_t size, size_t capacity, const void *source, size_t count) {
    if (!MDValidRing(memory, size, capacity) || !source || count > capacity) return 0;
    _Atomic uint64_t *read = memory;
    _Atomic uint64_t *write = (_Atomic uint64_t *)((uint8_t *)memory + 64);
    uint64_t tail = atomic_load_explicit(read, memory_order_acquire);
    uint64_t head = atomic_load_explicit(write, memory_order_relaxed);
    uint64_t used = head - tail;
    if (used > capacity || count > capacity - used) return 0;
    size_t start = (size_t)(head & (capacity - 1));
    size_t first = count < capacity - start ? count : capacity - start;
    memcpy((uint8_t *)memory + MDHeaderSize + start, source, first);
    memcpy((uint8_t *)memory + MDHeaderSize, (const uint8_t *)source + first, count - first);
    atomic_store_explicit(write, head + count, memory_order_release);
    return count;
}

size_t MDRingRead(void *memory, size_t size, size_t capacity, void *destination, size_t count) {
    if (!MDValidRing(memory, size, capacity) || !destination || count > capacity) return 0;
    _Atomic uint64_t *read = memory;
    _Atomic uint64_t *write = (_Atomic uint64_t *)((uint8_t *)memory + 64);
    uint64_t tail = atomic_load_explicit(read, memory_order_relaxed);
    uint64_t head = atomic_load_explicit(write, memory_order_acquire);
    uint64_t available = head - tail;
    if (available > capacity || count > available) return 0;
    size_t start = (size_t)(tail & (capacity - 1));
    size_t first = count < capacity - start ? count : capacity - start;
    memcpy(destination, (uint8_t *)memory + MDHeaderSize + start, first);
    memcpy((uint8_t *)destination + first, (uint8_t *)memory + MDHeaderSize, count - first);
    atomic_store_explicit(read, tail + count, memory_order_release);
    return count;
}

uint32_t MDAtomicLoad32(const void *memory) {
    return atomic_load_explicit((const _Atomic uint32_t *)memory, memory_order_acquire);
}

void MDAtomicStore32(void *memory, uint32_t value) {
    atomic_store_explicit((_Atomic uint32_t *)memory, value, memory_order_release);
}

void MDAtomicStore64(void *memory, uint64_t value) {
    atomic_store_explicit((_Atomic uint64_t *)memory, value, memory_order_release);
}

static _Thread_local _Atomic uint32_t *MDCurrentMarker;
static _Atomic(void *) MDWorkerMarker;
static pthread_key_t MDStackKey;
static pthread_once_t MDInstallOnce = PTHREAD_ONCE_INIT;
static bool MDStackKeyCreated;
static pthread_mutex_t MDInstallLock = PTHREAD_MUTEX_INITIALIZER;
static _Atomic bool MDInstalled;

static void MDFatalSignal(int number) {
    _Atomic uint32_t *marker = MDCurrentMarker;
    if (marker) atomic_store_explicit(marker, 2, memory_order_release);
    else {
        marker = atomic_load_explicit(&MDWorkerMarker, memory_order_acquire);
        if (marker) atomic_store_explicit(marker, 3, memory_order_release);
    }
    _exit(128 + number);
}

static void MDFreeStack(void *memory) {
    stack_t disabled = {0};
    disabled.ss_flags = SS_DISABLE;
    sigaltstack(&disabled, NULL);
    free(memory);
}

static void MDCreateStackKey(void) {
    MDStackKeyCreated = pthread_key_create(&MDStackKey, MDFreeStack) == 0;
}

bool MDCrashInstall(void) {
    pthread_once(&MDInstallOnce, MDCreateStackKey);
    if (!MDStackKeyCreated) return false;
    pthread_mutex_lock(&MDInstallLock);
    bool installed = true;
    const int signals[] = {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP, SIGSYS};
    struct sigaction action = {0};
    action.sa_handler = MDFatalSignal;
    action.sa_flags = SA_ONSTACK;
    sigemptyset(&action.sa_mask);
    for (size_t i = 0; i < sizeof(signals) / sizeof(signals[0]); i++) {
        struct sigaction current;
        if (sigaction(signals[i], NULL, &current) != 0 || current.sa_handler != MDFatalSignal || current.sa_flags != action.sa_flags) {
            if (sigaction(signals[i], &action, NULL) != 0) installed = false;
        }
    }
    atomic_store_explicit(&MDInstalled, installed, memory_order_release);
    pthread_mutex_unlock(&MDInstallLock);
    return installed;
}

void *MDCrashEnter(void *marker) {
    void *previous = MDCurrentMarker;
    if (MDInstalled && marker && !MDCrashInstall()) _exit(EXIT_FAILURE);
    if (MDInstalled && marker && !pthread_getspecific(MDStackKey)) {
        const size_t size = 128 * 1024;
        void *memory = malloc(size);
        if (memory) {
            stack_t stack = { .ss_sp = memory, .ss_size = size, .ss_flags = 0 };
            if (sigaltstack(&stack, NULL) == 0) pthread_setspecific(MDStackKey, memory);
            else free(memory);
        }
    }
    if (MDInstalled && marker) {
        sigset_t signals;
        sigemptyset(&signals);
        sigaddset(&signals, SIGSEGV);
        sigaddset(&signals, SIGBUS);
        sigaddset(&signals, SIGILL);
        sigaddset(&signals, SIGFPE);
        sigaddset(&signals, SIGABRT);
        sigaddset(&signals, SIGTRAP);
        sigaddset(&signals, SIGSYS);
        pthread_sigmask(SIG_UNBLOCK, &signals, NULL);
    }
    MDCurrentMarker = marker;
    return previous;
}

void MDCrashLeave(void *previous) {
    MDCurrentMarker = previous;
}

void MDCrashWorkerEnter(void *marker) {
    atomic_store_explicit(&MDWorkerMarker, marker, memory_order_release);
}

void MDCrashWorkerLeave(void) {
    atomic_store_explicit(&MDWorkerMarker, NULL, memory_order_release);
}
