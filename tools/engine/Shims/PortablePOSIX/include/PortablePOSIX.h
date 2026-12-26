#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <time.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef uint32_t posix_mode_t;
typedef int32_t posix_dev_t;
typedef uint64_t posix_ino_t;
typedef int64_t posix_off_t;
typedef uint32_t posix_useconds_t;

struct posix_timespec {
    intptr_t tv_sec;
    intptr_t tv_nsec;
};

struct posix_stat {
    int32_t st_dev;
    uint64_t st_ino;
    uint32_t st_mode;
    uint32_t st_nlink;
    uint32_t st_uid;
    int64_t st_size;
    int64_t st_blocks;
    int64_t st_blksize;
    struct posix_timespec st_atimespec;
    struct posix_timespec st_mtimespec;
    struct posix_timespec st_ctimespec;
    struct posix_timespec st_birthtimespec;
};

struct posix_statfs {
    uint64_t f_bsize;
    uint64_t f_blocks;
    uint64_t f_bavail;
    uint64_t f_bfree;
    uint32_t f_flags;
};

struct posix_dirent {
    uint64_t d_ino;
    uint16_t d_namlen;
    uint8_t d_type;
    char d_name[1024];
};

struct posix_utimbuf {
    int64_t actime;
    int64_t modtime;
};

struct posix_timeval {
    intptr_t tv_sec;
    int64_t tv_usec;
};

struct posix_tm {
    int32_t tm_sec;
    int32_t tm_min;
    int32_t tm_hour;
    int32_t tm_mday;
    int32_t tm_mon;
    int32_t tm_year;
    int32_t tm_wday;
    int32_t tm_yday;
    int32_t tm_isdst;
};

struct posix_DIR {
    void *_Nullable state;
};

static const int32_t POSIX_O_RDONLY = 0;
static const int32_t POSIX_O_WRONLY = 1;
static const int32_t POSIX_O_RDWR = 2;
static const int32_t POSIX_O_APPEND = 8;
static const int32_t POSIX_O_CREAT = 0x200;
static const int32_t POSIX_O_TRUNC = 0x400;
static const int32_t POSIX_O_EXCL = 0x800;

static const uint32_t POSIX_S_IFMT = 0170000;
static const uint32_t POSIX_S_IFDIR = 0040000;
static const uint32_t POSIX_S_IFREG = 0100000;
static const uint32_t POSIX_S_IFLNK = 0120000;
static const uint32_t POSIX_S_IRWXU = 0700;
static const uint32_t POSIX_S_IRUSR = 0400;
static const uint32_t POSIX_S_IWUSR = 0200;
static const uint32_t POSIX_S_IXUSR = 0100;

static const uint32_t POSIX_MNT_LOCAL = 0x1000;

static const int32_t POSIX_LOCK_SH = 1;
static const int32_t POSIX_LOCK_EX = 2;
static const int32_t POSIX_LOCK_NB = 4;
static const int32_t POSIX_LOCK_UN = 8;

static const int32_t POSIX_F_GETFD = 1;
static const int32_t POSIX_F_GETPATH = 50;
static const int32_t POSIX_F_FULLFSYNC = 51;

static const int32_t POSIX_CLOCK_REALTIME = 0;
static const int32_t POSIX_CLOCK_MONOTONIC = 1;
static const int32_t POSIX_CLOCK_MONOTONIC_RAW = 2;
static const int32_t POSIX_CLOCK_UPTIME_RAW = 3;

static const uint8_t POSIX_DT_UNKNOWN = 0;
static const uint8_t POSIX_DT_DIR = 4;
static const uint8_t POSIX_DT_REG = 8;
static const uint8_t POSIX_DT_LNK = 10;

int32_t posix_errno(int32_t system_error);
int32_t posix_open(const char *_Nonnull path, int32_t flags, uint32_t mode);
int32_t portable_close(int32_t fd) __attribute__((swift_name("posix_close(_:)")));
intptr_t posix_read(int32_t fd, void *_Nullable data, intptr_t count);
intptr_t posix_write(int32_t fd, const void *_Nullable data, intptr_t count);
intptr_t posix_pread(int32_t fd, void *_Nullable data, intptr_t count, int64_t offset);
intptr_t posix_pwrite(int32_t fd, const void *_Nullable data, intptr_t count, int64_t offset);
int64_t posix_lseek(int32_t fd, int64_t offset, int32_t whence);
int32_t posix_ftruncate(int32_t fd, int64_t size);
int32_t posix_truncate(const char *_Nonnull path, int64_t size);
int32_t posix_copy_contents(int32_t source, int32_t destination);
int32_t posix_fsync(int32_t fd);
int32_t posix_fcntl(int32_t fd, int32_t command, int32_t value);
int32_t posix_getpath(int32_t fd, void *_Nonnull path);
int32_t posix_flock(int32_t fd, int32_t operation);
int32_t posix_statPath(const char *_Nonnull path, struct posix_stat *_Nonnull value);
int32_t posix_lstat(const char *_Nonnull path, struct posix_stat *_Nonnull value);
int32_t posix_fstat(int32_t fd, struct posix_stat *_Nonnull value);
int32_t posix_statfsPath(const char *_Nonnull path, struct posix_statfs *_Nonnull value);
int32_t posix_unlink(const char *_Nonnull path);
int32_t posix_rename(const char *_Nonnull from, const char *_Nonnull to);
int32_t posix_link(const char *_Nonnull from, const char *_Nonnull to);
int32_t posix_mkdir(const char *_Nonnull path, uint32_t mode);
int32_t posix_rmdir(const char *_Nonnull path);
int32_t posix_chmod(const char *_Nonnull path, uint32_t mode);
int32_t posix_utime(const char *_Nonnull path, const struct posix_utimbuf *_Nullable times);
void posix_usleep(uint32_t microseconds);
struct posix_DIR *_Nullable posix_opendir(const char *_Nonnull path);
struct posix_dirent *_Nullable posix_readdir(struct posix_DIR *_Nonnull directory);
int32_t posix_closedir(struct posix_DIR *_Nonnull directory);
time_t posix_time(time_t *_Nullable value);
int32_t posix_gettimeofday(struct posix_timeval *_Nonnull value, void *_Nullable zone);
struct posix_tm *_Nullable posix_localtime_r(const time_t *_Nonnull time, struct posix_tm *_Nonnull value);
struct posix_tm *_Nullable posix_gmtime_r(const time_t *_Nonnull time, struct posix_tm *_Nonnull value);
time_t posix_timegm(struct posix_tm *_Nonnull value);
uint64_t posix_clock_nanoseconds(int32_t clock);
void posix_throttle_disk(void);
int32_t posix_getpid(void);
uint32_t posix_getuid(void);
int64_t posix_process_start(int32_t process);
int64_t posix_boot_identity(void);
int32_t posix_dirstat(const char *_Nonnull path, int64_t *_Nonnull size, uint64_t *_Nonnull count);

#ifdef __APPLE__
#include <Security/SecRandom.h>
#include <libkern/OSAtomic.h>
#include <os/lock.h>
#include <stdlib.h>
#else
typedef struct os_unfair_lock_s {
    uint64_t opaque;
} os_unfair_lock;

void os_unfair_lock_lock(os_unfair_lock *_Nonnull lock);
void os_unfair_lock_unlock(os_unfair_lock *_Nonnull lock);
static inline int32_t OSAtomicIncrement32(int32_t *_Nonnull value) {
    return __atomic_add_fetch(value, 1, __ATOMIC_SEQ_CST);
}

#if !defined(__ANDROID__) && (!defined(__GLIBC__) || __GLIBC__ * 100 + __GLIBC_MINOR__ < 236)
uint32_t arc4random(void);
uint32_t arc4random_uniform(uint32_t bound);
void arc4random_buf(void *_Nonnull data, intptr_t count);
#endif

typedef const void *_Nullable SecRandomRef;
static const SecRandomRef kSecRandomDefault = NULL;
static const int32_t errSecSuccess = 0;
int32_t SecRandomCopyBytes(SecRandomRef source, intptr_t count, void *_Nonnull data);
#endif

#ifdef _WIN32
typedef struct {
    uint64_t storage[8];
} pthread_mutex_t;
typedef struct {
    uint64_t storage;
} pthread_cond_t;
typedef struct {
    int32_t type;
} pthread_mutexattr_t;
typedef uint32_t pthread_t;
static const int32_t PTHREAD_MUTEX_RECURSIVE = 2;

int32_t pthread_mutexattr_init(pthread_mutexattr_t *_Nonnull value);
int32_t pthread_mutexattr_settype(pthread_mutexattr_t *_Nonnull value, int32_t type);
int32_t pthread_mutexattr_destroy(pthread_mutexattr_t *_Nonnull value);
int32_t pthread_mutex_init(pthread_mutex_t *_Nonnull mutex, const pthread_mutexattr_t *_Nullable attributes);
int32_t pthread_mutex_destroy(pthread_mutex_t *_Nonnull mutex);
int32_t pthread_mutex_lock(pthread_mutex_t *_Nonnull mutex);
int32_t pthread_mutex_trylock(pthread_mutex_t *_Nonnull mutex);
int32_t pthread_mutex_unlock(pthread_mutex_t *_Nonnull mutex);
int32_t pthread_cond_init(pthread_cond_t *_Nonnull condition, const void *_Nullable attributes);
int32_t pthread_cond_destroy(pthread_cond_t *_Nonnull condition);
int32_t pthread_cond_wait(pthread_cond_t *_Nonnull condition, pthread_mutex_t *_Nonnull mutex);
int32_t pthread_cond_signal(pthread_cond_t *_Nonnull condition);
int32_t pthread_cond_broadcast(pthread_cond_t *_Nonnull condition);
pthread_t pthread_self(void);
int32_t pthread_equal(pthread_t a, pthread_t b);
#endif

#ifdef __cplusplus
}
#endif
