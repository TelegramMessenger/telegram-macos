#ifdef __linux__
#define _GNU_SOURCE
#endif

#include "DeveloperSocket.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <poll.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/random.h>
#include <sys/stat.h>
#endif

static double monotonic_seconds(void) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) return 0;
    return (double)now.tv_sec + (double)now.tv_nsec * 1e-9;
}

static bool connect_socket(int fd, const struct sockaddr *address, socklen_t length) {
    if (fcntl(fd, F_SETFL, O_NONBLOCK) < 0) return false;
    if (connect(fd, address, length) == 0) return true;
    if (errno != EINPROGRESS) return false;
    double deadline = monotonic_seconds() + 5.0;
    struct pollfd item = { .fd = fd, .events = POLLOUT, .revents = 0 };
    for (;;) {
        double remaining = deadline - monotonic_seconds();
        if (remaining <= 0) break;
        int wait_ms = (int)ceil(remaining * 1000.0);
        int status = poll(&item, 1, wait_ms > 0 ? wait_ms : 1);
        if (status < 0 && errno == EINTR) continue;
        if (status < 0) return false;
        if (status == 0) break;
        int error = 0;
        socklen_t size = sizeof(error);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) != 0) return false;
        if (error == 0) return true;
        errno = error;
        return false;
    }
    errno = ETIMEDOUT;
    return false;
}

int loom_developer_socket_open(const char *path, bool listening) {
    struct sockaddr_un address;
    memset(&address, 0, sizeof(address));
    if (!path || path[0] != '/' || strlen(path) >= sizeof(address.sun_path)) {
        errno = ENAMETOOLONG;
        return -1;
    }
    size_t length = strlen(path) + 1;
    memcpy(address.sun_path, path, length);
    address.sun_family = AF_UNIX;
    socklen_t address_length = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + length);
#ifdef __APPLE__
    address.sun_len = (uint8_t)address_length;
#endif
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0) {
        int saved = errno;
        close(fd);
        errno = saved;
        return -1;
    }
    const struct sockaddr *endpoint = (const struct sockaddr *)&address;
    bool ok = listening
        ? bind(fd, endpoint, address_length) == 0
        : connect_socket(fd, endpoint, address_length);
    if (!ok) {
        int saved = errno;
        close(fd);
        errno = saved;
        return -1;
    }
    return fd;
}

bool loom_developer_socket_listen(int descriptor) {
    return descriptor >= 0 && listen(descriptor, 8) == 0;
}

bool loom_developer_socket_configure(int descriptor) {
    if (descriptor < 0) return false;
#ifdef __APPLE__
    int one = 1;
    if (setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one)) != 0) return false;
#endif
    return fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 && fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0;
}

bool loom_developer_socket_same_user(int descriptor) {
    if (descriptor < 0) return false;
#ifdef __APPLE__
    uid_t uid = 0;
    gid_t gid = 0;
    return getpeereid(descriptor, &uid, &gid) == 0 && uid == geteuid();
#elif defined(__linux__)
    struct ucred cred;
    socklen_t size = sizeof(cred);
    return getsockopt(descriptor, SOL_SOCKET, SO_PEERCRED, &cred, &size) == 0
        && size == sizeof(cred)
        && cred.uid == geteuid();
#else
    return false;
#endif
}

intptr_t loom_developer_socket_write(int descriptor, const uint8_t *bytes, size_t count, bool is_socket) {
#ifdef __linux__
    if (is_socket) {
        return send(descriptor, bytes, count, MSG_NOSIGNAL);
    }
#else
    (void)is_socket;
#endif
    return write(descriptor, bytes, count);
}

bool loom_developer_random_bytes(uint8_t *bytes, size_t count) {
    if (count == 0) return true;
    if (!bytes) return false;
#ifdef __APPLE__
    arc4random_buf(bytes, count);
    return true;
#elif defined(__linux__)
    size_t done = 0;
    while (done < count) {
        ssize_t n = getrandom(bytes + done, count - done, 0);
        if (n > 0) {
            done += (size_t)n;
            continue;
        }
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && errno == ENOSYS) break;
        return false;
    }
    if (done == count) return true;
    int fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    while (done < count) {
        ssize_t n = read(fd, bytes + done, count - done);
        if (n > 0) {
            done += (size_t)n;
            continue;
        }
        if (n < 0 && errno == EINTR) continue;
        close(fd);
        return false;
    }
    close(fd);
    return true;
#else
    return false;
#endif
}

#ifndef __APPLE__
struct timespec loom_directory_creation_time(int descriptor) {
    struct timespec created = { 0 };
#ifdef __linux__
    struct statx info;
    if (statx(descriptor, "", AT_EMPTY_PATH, STATX_BTIME, &info) == 0 && (info.stx_mask & STATX_BTIME)) {
        created.tv_sec = info.stx_btime.tv_sec;
        created.tv_nsec = info.stx_btime.tv_nsec;
    }
#endif
    return created;
}
#endif

bool loom_directory_list_names(int descriptor, size_t limit, LoomDirectoryEntryList *out) {
    if (!out) return false;
    out->items = NULL;
    out->count = 0;
    int fd = openat(descriptor, ".", O_DIRECTORY | O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    DIR *directory = fdopendir(fd);
    if (!directory) {
        close(fd);
        return false;
    }
    size_t capacity = 0;
    errno = 0;
    struct dirent *entry;
    while ((entry = readdir(directory))) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
        if (out->count >= limit) {
            closedir(directory);
            loom_directory_free_names(out);
            return false;
        }
        if (out->count == capacity) {
            size_t next = capacity == 0 ? 16 : capacity * 2;
            char **grown = realloc(out->items, next * sizeof(char *));
            if (!grown) {
                closedir(directory);
                loom_directory_free_names(out);
                return false;
            }
            out->items = grown;
            capacity = next;
        }
        char *copy = strdup(entry->d_name);
        if (!copy) {
            closedir(directory);
            loom_directory_free_names(out);
            return false;
        }
        out->items[out->count++] = copy;
        errno = 0;
    }
    bool complete = errno == 0;
    closedir(directory);
    if (!complete) {
        loom_directory_free_names(out);
        return false;
    }
    return true;
}

const char *loom_directory_entry_at(const LoomDirectoryEntryList *list, size_t index) {
    if (!list || index >= list->count) return NULL;
    return list->items[index];
}

void loom_directory_free_names(LoomDirectoryEntryList *list) {
    if (!list) return;
    for (size_t i = 0; i < list->count; i++) {
        free(list->items[i]);
    }
    free(list->items);
    list->items = NULL;
    list->count = 0;
}
