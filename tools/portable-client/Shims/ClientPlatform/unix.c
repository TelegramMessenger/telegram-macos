#if !defined(_WIN32)

#define _GNU_SOURCE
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
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>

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

enum { instance_limit = 65536 };

static int instance;
static char handed[instance_limit];
static void (*deliver)(const char *message);
static const struct timeval patience = {.tv_sec = 2};

static void *attend(void *context) {
    int peer;
    while ((peer = accept4(instance, NULL, NULL, SOCK_CLOEXEC)) >= 0 || errno == EINTR || errno == ECONNABORTED) {
        if (peer < 0) {
            continue;
        }
        setsockopt(peer, SOL_SOCKET, SO_RCVTIMEO, &patience, sizeof(patience));
        ssize_t length = recv(peer, handed, sizeof(handed), 0);
        if (length > 0 && handed[length - 1] == 0) {
            deliver(handed);
            send(peer, "", 1, MSG_NOSIGNAL);
        }
        close(peer);
    }
    return context;
}

static bool hand(const struct sockaddr_un *address, const char *message) {
    for (int attempt = 0; attempt < 50; attempt++) {
        char answer;
        int peer = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0);
        if (peer < 0) {
            usleep(40000);
            continue;
        }
        setsockopt(peer, SOL_SOCKET, SO_RCVTIMEO, &patience, sizeof(patience));
        bool is_open = connect(peer, (const struct sockaddr *)address, sizeof(*address)) == 0;
        bool is_taken = is_open && send(peer, message, strlen(message) + 1, MSG_NOSIGNAL) > 0 && recv(peer, &answer, 1, 0) == 1;
        close(peer);
        if (is_open) {
            return is_taken;
        }
        usleep(40000);
    }
    return false;
}

static bool is_private(const char *folder) {
    struct stat found;
    return (mkdir(folder, 0700) == 0 || errno == EEXIST) && lstat(folder, &found) == 0 && S_ISDIR(found.st_mode) && found.st_uid == geteuid()
        && ((found.st_mode & 0777) == 0700 || chmod(folder, 0700) == 0);
}

bool client_instance(const char *folder, const char *message, void (*received)(const char *message)) {
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    char own[sizeof(address.sun_path)], lock[sizeof(address.sun_path)];
    pthread_t thread;
    snprintf(own, sizeof(own), "%s/instance", folder);
    snprintf(lock, sizeof(lock), "%s/lock", own);
    int length = snprintf(address.sun_path, sizeof(address.sun_path), "%s/socket", own);
    if (length < 0 || (size_t)length >= sizeof(address.sun_path) || strlen(message) >= instance_limit || !is_private(own)) {
        return false;
    }
    int guard = open(lock, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (guard < 0) {
        return false;
    }
    if (flock(guard, LOCK_EX | LOCK_NB) != 0) {
        bool is_running = errno == EWOULDBLOCK;
        close(guard);
        return is_running && hand(&address, message);
    }
    unlink(address.sun_path);
    deliver = received;
    instance = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0);
    if (instance >= 0 && bind(instance, (const struct sockaddr *)&address, sizeof(address)) == 0 && chmod(address.sun_path, 0600) == 0 && listen(instance, 8) == 0
        && pthread_create(&thread, NULL, attend, NULL) == 0) {
        pthread_detach(thread);
    } else {
        if (instance >= 0) {
            close(instance);
            instance = -1;
        }
        close(guard);
    }
    return false;
}
#else
bool client_instance(const char *folder, const char *message, void (*received)(const char *message)) {
    (void)folder, (void)message, (void)received;
    return false;
}

void client_main_queue_watch(void (*signal)(void)) {
    (void)signal;
}

void client_main_queue_drain(void) {}
#endif

static int32_t pass(const uint8_t *data, int32_t count, uint8_t *result, int32_t capacity) {
    if (count < 0 || count > capacity) {
        return -1;
    }
    if (count > 0) {
        memcpy(result, data, (size_t)count);
    }
    return count;
}

int32_t client_protect(const uint8_t *data, int32_t count, uint8_t *result, int32_t capacity) {
    return pass(data, count, result, capacity);
}

int32_t client_unprotect(const uint8_t *data, int32_t count, uint8_t *result, int32_t capacity) {
    return pass(data, count, result, capacity);
}

#endif
