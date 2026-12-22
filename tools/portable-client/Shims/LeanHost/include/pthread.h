#pragma once

#ifdef _WIN32
#include <stdint.h>

typedef struct {
    void *state;
} pthread_once_t;

#define PTHREAD_ONCE_INIT {0}

int32_t pthread_once(pthread_once_t *control, void (*routine)(void));
#else
#include_next <pthread.h>
#endif
