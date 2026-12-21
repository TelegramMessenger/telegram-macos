#include "DocumentNative.h"
#include <stdatomic.h>
#include <stddef.h>
#include <pthread.h>
#include <signal.h>
#include <stdlib.h>
#include <BoundedMemoryNative.h>

_Static_assert(ATOMIC_POINTER_LOCK_FREE == 2, "Signal attribution requires lock-free pointers");
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Signal attribution requires lock-free words");
#define DOCUMENT_CRASH_LANES 2
static _Atomic(uint32_t *) active_markers[DOCUMENT_CRASH_LANES];
static _Atomic(uintptr_t) active_threads[DOCUMENT_CRASH_LANES];

static pthread_key_t signal_stack_key;
static bool signal_stack_key_ready;
static pthread_once_t signal_stack_once = PTHREAD_ONCE_INIT;

static uint32_t *document_crash_set_lane_marker(int32_t lane, uint32_t *marker) {
    if (lane < 0 || lane >= DOCUMENT_CRASH_LANES) {
        return NULL;
    }
    atomic_store_explicit(&active_threads[lane], marker != NULL ? (uintptr_t)pthread_self() : 0, memory_order_release);
    return atomic_exchange_explicit(&active_markers[lane], marker, memory_order_acq_rel);
}

uintptr_t document_crash_enter_lane(int32_t lane, IOSurfaceRef board, size_t offset) {
    uint32_t *marker = board != NULL ? BMWordAddress(board, offset) : NULL;
    return (uintptr_t)document_crash_set_lane_marker(lane, marker);
}

void document_crash_leave_lane(int32_t lane, uintptr_t previous) {
    document_crash_set_lane_marker(lane, (uint32_t *)previous);
}

static void document_release_signal_stack(void *stack) {
    stack_t disabled = {0};
    disabled.ss_flags = SS_DISABLE;
    sigaltstack(&disabled, NULL);
    free(stack);
}

static void document_create_signal_stack_key(void) {
    signal_stack_key_ready = pthread_key_create(&signal_stack_key, document_release_signal_stack) == 0;
}

void document_crash_prepare_signal_stacks(void) {
    pthread_once(&signal_stack_once, document_create_signal_stack_key);
}

bool document_crash_prepare_thread(size_t stackSize) {
    document_crash_prepare_signal_stacks();
    if (!signal_stack_key_ready || stackSize == 0) {
        return false;
    }
    if (pthread_getspecific(signal_stack_key) != NULL) {
        return true;
    }
    void *stack = malloc(stackSize);
    if (stack == NULL) {
        return false;
    }
    stack_t alternate = { .ss_sp = stack, .ss_size = stackSize, .ss_flags = 0 };
    if (sigaltstack(&alternate, NULL) == 0) {
        pthread_setspecific(signal_stack_key, stack);
        return true;
    }
    free(stack);
    return false;
}

void document_crash_mark_active(void) {
    uintptr_t current = (uintptr_t)pthread_self();
    uint32_t *markers[DOCUMENT_CRASH_LANES];
    int active = 0;
    for (int lane = 0; lane < DOCUMENT_CRASH_LANES; lane++) {
        markers[lane] = atomic_load_explicit(&active_markers[lane], memory_order_acquire);
        if (markers[lane] == NULL) {
            continue;
        }
        if (atomic_load_explicit(&active_threads[lane], memory_order_acquire) == current) {
            atomic_store_explicit((_Atomic(uint32_t) *)markers[lane], 2, memory_order_release);
            return;
        }
        active += 1;
    }
    uint32_t value = active == 1 ? 2 : 3;
    for (int lane = 0; lane < DOCUMENT_CRASH_LANES; lane++) {
        if (markers[lane] != NULL) {
            atomic_store_explicit((_Atomic(uint32_t) *)markers[lane], value, memory_order_release);
        }
    }
}
