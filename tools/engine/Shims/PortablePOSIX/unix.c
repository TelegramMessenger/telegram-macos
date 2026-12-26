#if !defined(_WIN32)

#define _GNU_SOURCE
#include "PortablePOSIX.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#endif
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
#include <utime.h>

int32_t posix_errno(int32_t system_error) { return system_error; }

int32_t posix_open(const char *path, int32_t flags, uint32_t mode) {
    int native = (flags & 3) == 0 ? O_RDONLY : (flags & 3) == 1 ? O_WRONLY : O_RDWR;
    native |= (flags & POSIX_O_APPEND ? O_APPEND : 0) | (flags & POSIX_O_CREAT ? O_CREAT : 0) | (flags & POSIX_O_TRUNC ? O_TRUNC : 0) | (flags & POSIX_O_EXCL ? O_EXCL : 0) | O_CLOEXEC;
    return open(path, native, (mode_t)mode);
}

int32_t portable_close(int32_t fd) { return close(fd); }
intptr_t posix_read(int32_t fd, void *data, intptr_t count) { return read(fd, data, (size_t)count); }
intptr_t posix_write(int32_t fd, const void *data, intptr_t count) { return write(fd, data, (size_t)count); }
intptr_t posix_pread(int32_t fd, void *data, intptr_t count, int64_t offset) { return pread(fd, data, (size_t)count, offset); }
intptr_t posix_pwrite(int32_t fd, const void *data, intptr_t count, int64_t offset) { return pwrite(fd, data, (size_t)count, offset); }
int64_t posix_lseek(int32_t fd, int64_t offset, int32_t whence) { return lseek(fd, offset, whence); }
int32_t posix_ftruncate(int32_t fd, int64_t size) { return ftruncate(fd, size); }
int32_t posix_fsync(int32_t fd) { return fsync(fd); }

int32_t posix_fcntl(int32_t fd, int32_t command, int32_t value) {
    return command == POSIX_F_FULLFSYNC ? fsync(fd) : fcntl(fd, F_GETFD, value);
}

int32_t posix_getpath(int32_t fd, void *path) {
#ifdef __linux__
    char link[64];
    snprintf(link, sizeof(link), "/proc/self/fd/%d", fd);
    ssize_t count = readlink(link, path, 1023);
    if (count < 0) {
        return -1;
    }
    ((char *)path)[count] = 0;
    return 0;
#else
    return fcntl(fd, F_GETPATH, path);
#endif
}

int32_t posix_flock(int32_t fd, int32_t operation) { return flock(fd, operation); }

static int32_t convert(int32_t result, const struct stat *source, struct posix_stat *value) {
    if (result != 0) {
        return result;
    }
    memset(value, 0, sizeof(*value));
    value->st_dev = (uint64_t)source->st_dev;
    value->st_ino = source->st_ino;
    value->st_mode = source->st_mode;
    value->st_nlink = (uint32_t)source->st_nlink;
    value->st_uid = source->st_uid;
    value->st_size = source->st_size;
    value->st_blocks = source->st_blocks;
    value->st_blksize = source->st_blksize;
#ifdef __linux__
    value->st_atimespec = (struct posix_timespec){source->st_atim.tv_sec, source->st_atim.tv_nsec};
    value->st_mtimespec = (struct posix_timespec){source->st_mtim.tv_sec, source->st_mtim.tv_nsec};
    value->st_ctimespec = (struct posix_timespec){source->st_ctim.tv_sec, source->st_ctim.tv_nsec};
    value->st_birthtimespec = value->st_ctimespec;
#else
    value->st_atimespec = (struct posix_timespec){source->st_atimespec.tv_sec, source->st_atimespec.tv_nsec};
    value->st_mtimespec = (struct posix_timespec){source->st_mtimespec.tv_sec, source->st_mtimespec.tv_nsec};
    value->st_ctimespec = (struct posix_timespec){source->st_ctimespec.tv_sec, source->st_ctimespec.tv_nsec};
    value->st_birthtimespec = (struct posix_timespec){source->st_birthtimespec.tv_sec, source->st_birthtimespec.tv_nsec};
#endif
    return 0;
}

int32_t posix_statPath(const char *path, struct posix_stat *value) {
    struct stat info;
    return convert(stat(path, &info), &info, value);
}

int32_t posix_lstat(const char *path, struct posix_stat *value) {
    struct stat info;
    return convert(lstat(path, &info), &info, value);
}

int32_t posix_fstat(int32_t fd, struct posix_stat *value) {
    struct stat info;
    return convert(fstat(fd, &info), &info, value);
}

int32_t posix_statfsPath(const char *path, struct posix_statfs *value) {
    struct statvfs info;
    if (statvfs(path, &info) != 0) {
        return -1;
    }
    *value = (struct posix_statfs){info.f_frsize, info.f_blocks, info.f_bavail, info.f_bfree, POSIX_MNT_LOCAL};
    return 0;
}

int32_t posix_unlink(const char *path) { return unlink(path); }
int32_t posix_rename(const char *from, const char *to) { return rename(from, to); }
int32_t posix_link(const char *from, const char *to) { return link(from, to); }
int32_t posix_mkdir(const char *path, uint32_t mode) { return mkdir(path, (mode_t)mode); }
int32_t posix_rmdir(const char *path) { return rmdir(path); }
int32_t posix_chmod(const char *path, uint32_t mode) { return chmod(path, (mode_t)mode); }

int32_t posix_utime(const char *path, const struct posix_utimbuf *times) {
    if (times == NULL) {
        return utime(path, NULL);
    }
    struct utimbuf value = {.actime = times->actime, .modtime = times->modtime};
    return utime(path, &value);
}

void posix_usleep(uint32_t microseconds) { usleep(microseconds); }

struct listing {
    DIR *directory;
    struct posix_dirent entry;
};

struct posix_DIR *posix_opendir(const char *path) {
    DIR *native = opendir(path);
    if (native == NULL) {
        return NULL;
    }
    struct listing *listing = calloc(1, sizeof(struct listing));
    struct posix_DIR *directory = calloc(1, sizeof(struct posix_DIR));
    if (listing == NULL || directory == NULL) {
        free(listing);
        free(directory);
        closedir(native);
        return NULL;
    }
    listing->directory = native;
    directory->state = listing;
    return directory;
}

struct posix_dirent *posix_readdir(struct posix_DIR *directory) {
    struct listing *listing = directory->state;
    struct dirent *entry = readdir(listing->directory);
    if (entry == NULL) {
        return NULL;
    }
    listing->entry.d_ino = entry->d_ino;
    listing->entry.d_type = entry->d_type;
    int written = snprintf(listing->entry.d_name, sizeof(listing->entry.d_name), "%s", entry->d_name);
    if (written < 0) {
        listing->entry.d_name[0] = '\0';
        listing->entry.d_namlen = 0;
    } else if ((size_t)written >= sizeof(listing->entry.d_name)) {
        listing->entry.d_namlen = (uint16_t)(sizeof(listing->entry.d_name) - 1);
    } else {
        listing->entry.d_namlen = (uint16_t)written;
    }
    return &listing->entry;
}

int32_t posix_closedir(struct posix_DIR *directory) {
    struct listing *listing = directory->state;
    int32_t result = closedir(listing->directory);
    free(listing);
    free(directory);
    return result;
}

time_t posix_time(time_t *value) {
    int64_t now = time(NULL);
    if (value != NULL) {
        *value = now;
    }
    return now;
}

int32_t posix_gettimeofday(struct posix_timeval *value, void *zone) {
    (void)zone;
    struct timeval now;
    int32_t result = gettimeofday(&now, NULL);
    *value = (struct posix_timeval){now.tv_sec, now.tv_usec};
    return result;
}

static struct posix_tm *convert_time(const struct tm *source, struct posix_tm *value) {
    *value = (struct posix_tm){source->tm_sec, source->tm_min, source->tm_hour, source->tm_mday, source->tm_mon, source->tm_year, source->tm_wday, source->tm_yday, source->tm_isdst};
    return value;
}

struct posix_tm *posix_localtime_r(const time_t *time, struct posix_tm *value) {
    struct tm result;
    time_t native = (time_t)*time;
    return localtime_r(&native, &result) == NULL ? NULL : convert_time(&result, value);
}

struct posix_tm *posix_gmtime_r(const time_t *time, struct posix_tm *value) {
    struct tm result;
    time_t native = (time_t)*time;
    return gmtime_r(&native, &result) == NULL ? NULL : convert_time(&result, value);
}

time_t posix_timegm(struct posix_tm *value) {
    struct tm source = {.tm_sec = value->tm_sec, .tm_min = value->tm_min, .tm_hour = value->tm_hour, .tm_mday = value->tm_mday, .tm_mon = value->tm_mon, .tm_year = value->tm_year};
    int64_t result = timegm(&source);
    convert_time(&source, value);
    return result;
}

int32_t posix_getpid(void) { return getpid(); }
uint32_t posix_getuid(void) { return getuid(); }

int64_t posix_process_start(int32_t process) {
#ifdef __linux__
    char path[64];
    char line[1024];
    snprintf(path, sizeof(path), "/proc/%d/stat", process);
    FILE *file = fopen(path, "r");
    if (file == NULL) {
        return 0;
    }
    size_t count = fread(line, 1, sizeof(line) - 1, file);
    fclose(file);
    line[count] = 0;
    char *field = strrchr(line, ')');
    for (int32_t index = 0; field != NULL && index < 20; index++) {
        field = strchr(field + 1, ' ');
    }
    return field == NULL ? 0 : strtoll(field + 1, NULL, 10);
#else
    return kill(process, 0) == 0 ? 1 : 0;
#endif
}

int64_t posix_boot_identity(void) {
#ifdef __linux__
    FILE *file = fopen("/proc/sys/kernel/random/boot_id", "r");
    if (file == NULL) {
        return 0;
    }
    unsigned int first = 0;
    unsigned int second = 0;
    int found = fscanf(file, "%8x-%4x", &first, &second);
    fclose(file);
    return found == 2 ? (int64_t)first << 16 | second : 0;
#else
    struct timeval started;
    size_t size = sizeof(started);
    return sysctlbyname("kern.boottime", &started, &size, NULL, 0) == 0 ? started.tv_sec : 0;
#endif
}

#ifdef __linux__
_Static_assert(sizeof(os_unfair_lock) >= sizeof(uint32_t), "lock storage");

#include <linux/futex.h>
#include <sys/syscall.h>

void os_unfair_lock_lock(os_unfair_lock *lock) {
    uint32_t *word = (uint32_t *)lock;
    uint32_t expected = 0;
    if (__atomic_compare_exchange_n(word, &expected, 1, false, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
        return;
    }
    while (__atomic_exchange_n(word, 2, __ATOMIC_ACQUIRE) != 0) {
        syscall(SYS_futex, word, FUTEX_WAIT_PRIVATE, 2, NULL, NULL, 0);
    }
}

void os_unfair_lock_unlock(os_unfair_lock *lock) {
    uint32_t *word = (uint32_t *)lock;
    if (__atomic_exchange_n(word, 0, __ATOMIC_RELEASE) == 2) {
        syscall(SYS_futex, word, FUTEX_WAKE_PRIVATE, 1, NULL, NULL, 0);
    }
}
#endif

uint64_t posix_clock_nanoseconds(int32_t clock) {
    struct timespec value;
#ifdef __APPLE__
    clockid_t native = clock == POSIX_CLOCK_REALTIME ? CLOCK_REALTIME : clock == POSIX_CLOCK_MONOTONIC ? CLOCK_MONOTONIC : clock == POSIX_CLOCK_MONOTONIC_RAW ? CLOCK_MONOTONIC_RAW : CLOCK_UPTIME_RAW;
#else
    clockid_t native = clock == POSIX_CLOCK_REALTIME ? CLOCK_REALTIME : clock == POSIX_CLOCK_UPTIME_RAW ? CLOCK_MONOTONIC : CLOCK_BOOTTIME;
#endif
    clock_gettime(native, &value);
    return (uint64_t)value.tv_sec * 1000000000 + (uint64_t)value.tv_nsec;
}

void posix_throttle_disk(void) {
#ifdef __APPLE__
    setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_THROTTLE);
#endif
}

#endif
