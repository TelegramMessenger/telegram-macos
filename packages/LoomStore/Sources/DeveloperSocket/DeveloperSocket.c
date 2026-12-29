#ifndef _WIN32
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
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/random.h>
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
#ifdef SOCK_CLOEXEC
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
#else
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
#endif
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

int loom_developer_socket_accept(int descriptor) {
#ifdef __linux__
    return accept4(descriptor, NULL, NULL, SOCK_CLOEXEC);
#else
    int fd = accept(descriptor, NULL, NULL);
    if (fd >= 0 && fcntl(fd, F_SETFD, FD_CLOEXEC) < 0) {
        int saved = errno;
        close(fd);
        errno = saved;
        return -1;
    }
    return fd;
#endif
}

void loom_developer_socket_shutdown(int descriptor) {
    shutdown(descriptor, SHUT_RDWR);
}

void loom_developer_socket_close_after_send(int descriptor) {
    loom_file_close(descriptor);
}

static bool wait_until_ready(int descriptor, short events, double deadline) {
    struct pollfd item = { .fd = descriptor, .events = events, .revents = 0 };
    for (;;) {
        double remaining = deadline - monotonic_seconds();
        if (remaining <= 0) return false;
        int status = poll(&item, 1, isinf(remaining) ? -1 : (int)ceil(remaining * 1000.0));
        if (status > 0) return true;
        if (status == 0 || errno != EINTR) return false;
    }
}

LoomTransfer loom_developer_read(int descriptor, uint8_t *bytes, size_t capacity, size_t *count, double seconds) {
    double deadline = monotonic_seconds() + seconds;
    *count = 0;
    for (;;) {
        if (!wait_until_ready(descriptor, POLLIN, deadline)) return LoomTransferTimedOut;
        ssize_t received = read(descriptor, bytes, capacity);
        if (received > 0) {
            *count = (size_t)received;
            return LoomTransferDone;
        }
        if (received == 0 || (errno != EINTR && errno != EAGAIN)) return LoomTransferClosed;
    }
}

static ssize_t send_bytes(int descriptor, const uint8_t *bytes, size_t count, bool is_socket) {
#ifdef __linux__
    if (is_socket) return send(descriptor, bytes, count, MSG_NOSIGNAL);
#else
    (void)is_socket;
#endif
    return write(descriptor, bytes, count);
}

LoomTransfer loom_developer_write(int descriptor, const uint8_t *bytes, size_t count, bool is_socket, double seconds) {
    double deadline = monotonic_seconds() + seconds;
    size_t done = 0;
    while (done < count) {
        if (is_socket && !wait_until_ready(descriptor, POLLOUT, deadline)) return LoomTransferTimedOut;
        ssize_t sent = send_bytes(descriptor, bytes + done, count - done, is_socket);
        if (sent > 0) {
            done += (size_t)sent;
        } else if (sent == 0 || (errno != EINTR && errno != EAGAIN)) {
            return LoomTransferClosed;
        }
    }
    return LoomTransferDone;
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

static LoomFileInfo describe(const struct stat *info) {
    LoomFileInfo result = {
        .kind = S_ISREG(info->st_mode) ? LoomFileRegular : S_ISDIR(info->st_mode) ? LoomFileFolder : S_ISSOCK(info->st_mode) ? LoomFileSocket : LoomFileOther,
        .device = (int64_t)info->st_dev,
        .inode = (uint64_t)info->st_ino,
        .size = (int64_t)info->st_size,
        .permissions = (uint32_t)(info->st_mode & 0777),
        .single_link = info->st_nlink == 1,
        .owned = info->st_uid == geteuid()
    };
#ifdef __APPLE__
    result.modified_seconds = info->st_mtimespec.tv_sec;
    result.modified_nanoseconds = info->st_mtimespec.tv_nsec;
#else
    result.modified_seconds = info->st_mtim.tv_sec;
    result.modified_nanoseconds = info->st_mtim.tv_nsec;
#endif
    return result;
}

static int folder_or_current(int folder) {
    return folder < 0 ? AT_FDCWD : folder;
}

bool loom_file_info(int descriptor, LoomFileInfo *out) {
    struct stat info;
    if (fstat(descriptor, &info) != 0) return false;
    *out = describe(&info);
    return true;
}

bool loom_file_info_at(int folder, const char *name, LoomFileInfo *out) {
    struct stat info;
    if (fstatat(folder_or_current(folder), name, &info, AT_SYMLINK_NOFOLLOW) != 0) {
        *out = (LoomFileInfo){ .kind = LoomFileMissing };
        return errno == ENOENT;
    }
    *out = describe(&info);
    return true;
}

bool loom_folder_created(int descriptor, int64_t *seconds, int64_t *nanoseconds) {
    *seconds = 0;
    *nanoseconds = 0;
#ifdef __APPLE__
    struct stat info;
    if (fstat(descriptor, &info) != 0) return false;
    *seconds = info.st_birthtimespec.tv_sec;
    *nanoseconds = info.st_birthtimespec.tv_nsec;
#elif defined(__linux__) && !defined(__ANDROID__)
    struct statx info;
    if (statx(descriptor, "", AT_EMPTY_PATH, STATX_BTIME, &info) == 0 && (info.stx_mask & STATX_BTIME)) {
        *seconds = info.stx_btime.tv_sec;
        *nanoseconds = info.stx_btime.tv_nsec;
    }
#endif
    return true;
}

int loom_folder_open(int folder, const char *name, bool follow_links) {
    return openat(folder_or_current(folder), name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | (follow_links ? 0 : O_NOFOLLOW));
}

bool loom_folder_create(int folder, const char *name) {
    return mkdirat(folder, name, 0700) == 0 || errno == EEXIST;
}

int loom_file_open(int folder, const char *name) {
    return openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
}

bool loom_file_read(int descriptor, uint8_t *bytes, size_t capacity, size_t *count) {
    ssize_t received;
    do {
        received = read(descriptor, bytes, capacity);
    } while (received < 0 && errno == EINTR);
    *count = received > 0 ? (size_t)received : 0;
    return received >= 0;
}

int loom_file_create(int folder, const char *name) {
    return openat(folder, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
}

int loom_file_lock(int folder, const char *name, bool wait) {
    int descriptor = openat(folder, name, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (descriptor < 0) return -1;
    if (flock(descriptor, wait ? LOCK_EX : LOCK_EX | LOCK_NB) == 0) return descriptor;
    close(descriptor);
    return -1;
}

int loom_file_duplicate(int descriptor) {
    return fcntl(descriptor, F_DUPFD_CLOEXEC, 0);
}

bool loom_file_set_permissions(int descriptor, uint32_t permissions) {
    return fchmod(descriptor, (mode_t)permissions) == 0;
}

bool loom_file_set_permissions_at(const char *path, uint32_t permissions) {
    return chmod(path, (mode_t)permissions) == 0;
}

bool loom_file_replace(int folder, const char *from, const char *to) {
    return renameat(folder, from, folder, to) == 0;
}

bool loom_file_remove(int folder, const char *name) {
    return unlinkat(folder_or_current(folder), name, 0) == 0;
}

void loom_file_close(int descriptor) {
    close(descriptor);
}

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
#endif
