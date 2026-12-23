#if !defined(_WIN32)

#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <unistd.h>

#include "ClientPlatform.h"

void client_output_prepare(void) {
    signal(SIGPIPE, SIG_IGN);
    for (int descriptor = 0; descriptor <= 2; descriptor++) {
        if (fcntl(descriptor, F_GETFD) < 0) {
            open("/dev/null", O_RDWR);
        }
    }
}

void client_time_zone_prepare(void (*read)(void)) {
    (void)read;
}

#if defined(__linux__)
#include <poll.h>
#include <pthread.h>

int _dispatch_get_main_queue_handle_4CF(void);
void _dispatch_main_queue_callback_4CF(void *message);

static int ready;
static void (*notify)(void);

static void *watch(void *context) {
    struct pollfd wait = {.fd = ready, .events = POLLIN};
    while (1) {
        if (poll(&wait, 1, -1) > 0) {
            uint64_t value;
            if (read(ready, &value, sizeof(value)) > 0) {
                notify();
            }
        }
    }
    return context;
}

void client_main_queue_watch(void (*signal)(void)) {
    pthread_t thread;
    notify = signal;
    ready = _dispatch_get_main_queue_handle_4CF();
    if (pthread_create(&thread, NULL, watch, NULL) == 0) {
        pthread_detach(thread);
    }
}

void client_main_queue_drain(void) {
    _dispatch_main_queue_callback_4CF(NULL);
}
#else
void client_main_queue_watch(void (*signal)(void)) {
    (void)signal;
}

void client_main_queue_drain(void) {}
#endif

static int32_t pass(const uint8_t *data, int32_t count, uint8_t *result, int32_t capacity) {
    if (count > capacity) {
        return -1;
    }
    memcpy(result, data, (size_t)count);
    return count;
}

int32_t client_protect(const uint8_t *data, int32_t count, uint8_t *result, int32_t capacity) {
    return pass(data, count, result, capacity);
}

int32_t client_unprotect(const uint8_t *data, int32_t count, uint8_t *result, int32_t capacity) {
    return pass(data, count, result, capacity);
}

#endif
