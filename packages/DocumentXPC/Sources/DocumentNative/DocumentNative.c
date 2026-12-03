#include "DocumentNative.h"
#include <stdatomic.h>
#include <stddef.h>
#include <pthread.h>

_Static_assert(ATOMIC_POINTER_LOCK_FREE == 2, "Signal attribution requires lock-free pointers");
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Signal attribution requires lock-free words");
#define DOCUMENT_CRASH_LANES 2
static _Atomic(uint32_t *) active_markers[DOCUMENT_CRASH_LANES];
static _Atomic(uintptr_t) active_threads[DOCUMENT_CRASH_LANES];

uint32_t *document_crash_set_lane_marker(int32_t lane, uint32_t *marker) {
    if (lane < 0 || lane >= DOCUMENT_CRASH_LANES) {
        return NULL;
    }
    atomic_store_explicit(&active_threads[lane], marker != NULL ? (uintptr_t)pthread_self() : 0, memory_order_release);
    return atomic_exchange_explicit(&active_markers[lane], marker, memory_order_acq_rel);
}

uint32_t *document_crash_set_marker(uint32_t *marker) {
    return document_crash_set_lane_marker(0, marker);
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
