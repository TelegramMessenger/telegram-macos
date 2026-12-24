#ifdef _WIN32
#include <windows.h>
#include "include/pthread.h"

static BOOL CALLBACK run_once(PINIT_ONCE once, PVOID routine, PVOID *context) {
    (void)once;
    (void)context;
    ((void (*)(void))routine)();
    return TRUE;
}

int32_t pthread_once(pthread_once_t *control, void (*routine)(void)) {
    return InitOnceExecuteOnce((PINIT_ONCE)control, run_once, (PVOID)routine, NULL) ? 0 : 1;
}
#endif
