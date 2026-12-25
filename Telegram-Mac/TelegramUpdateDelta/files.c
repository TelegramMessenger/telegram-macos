#include "files.h"

#include <CommonCrypto/CommonDigest.h>
#include <CoreFoundation/CoreFoundation.h>
#include <copyfile.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <fts.h>
#include <limits.h>
#include <mach/mach.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/clonefile.h>
#include <sys/param.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <unistd.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#include <sandbox.h>
#pragma clang diagnostic pop

#define PERMISSION_FLAGS (S_IRWXU | S_IRWXG | S_IRWXO | S_ISUID | S_ISGID | S_ISVTX)

#ifndef TELEGRAM_UPDATE_DELTA_CPU_SECONDS
#define TELEGRAM_UPDATE_DELTA_CPU_SECONDS 300
#endif

#ifndef TELEGRAM_UPDATE_DELTA_MEMORY_BYTES
#define TELEGRAM_UPDATE_DELTA_MEMORY_BYTES (1536ULL << 20)
#endif

#ifndef TELEGRAM_UPDATE_DELTA_DISK_BYTES
#define TELEGRAM_UPDATE_DELTA_DISK_BYTES (2ULL << 30)
#endif

#ifndef TELEGRAM_UPDATE_DELTA_FILE_BYTES
#define TELEGRAM_UPDATE_DELTA_FILE_BYTES (1ULL << 30)
#endif

#ifndef TELEGRAM_UPDATE_DELTA_AFTER_READ
#define TELEGRAM_UPDATE_DELTA_AFTER_READ()
#endif

#ifndef TELEGRAM_UPDATE_DELTA_BEFORE_WRITE
#define TELEGRAM_UPDATE_DELTA_BEFORE_WRITE(destination, relative)
#endif

enum {
    DeltaDescriptor = 3,
    SourceDescriptor = 4,
    OutputDescriptor = 5
};

static const rlim_t CPULimit = TELEGRAM_UPDATE_DELTA_CPU_SECONDS;
static const rlim_t FileSizeLimit = TELEGRAM_UPDATE_DELTA_FILE_BYTES;
static const rlim_t DescriptorLimit = 256;
static const size_t EntryLimit = 100000;
static const uint64_t MemoryLimit = TELEGRAM_UPDATE_DELTA_MEMORY_BYTES;
static const uint64_t DiskLimit = TELEGRAM_UPDATE_DELTA_DISK_BYTES;
static uint64_t sourceBytes = 0;
static uint64_t sourceEntries = 0;
static char outputRoot[MAXPATHLEN];
static char sourceApp[MAXPATHLEN];
static char outputApp[MAXPATHLEN];

__attribute__((format(printf, 1, 2), noreturn))
static void failWith(const char *format, ...)
{
    char message[1024];
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(message, sizeof(message), format, arguments);
    va_end(arguments);
    deltaFail(message);
}

void deltaFail(const char *message)
{
    fputs("TelegramUpdateDelta: ", stderr);
    fputs(message, stderr);
    fputc('\n', stderr);
    exit(1);
}

static void limitResources(void)
{
    struct rlimit cpu = { CPULimit, CPULimit };
    struct rlimit fileSize = { FileSizeLimit, FileSizeLimit };
    struct rlimit core = { 0, 0 };
    struct rlimit descriptors = { DescriptorLimit, DescriptorLimit };
    if (setrlimit(RLIMIT_CPU, &cpu) != 0 || setrlimit(RLIMIT_FSIZE, &fileSize) != 0 || setrlimit(RLIMIT_CORE, &core) != 0 || setrlimit(RLIMIT_NOFILE, &descriptors) != 0) {
        failWith("can't set resource limits: %s", strerror(errno));
    }
    signal(SIGXFSZ, SIG_IGN);
    signal(SIGPIPE, SIG_IGN);
}

static bool treeBytes(const char *root, bool strict, uint64_t *bytes, uint64_t *entries)
{
    char path[MAXPATHLEN];
    if (strlcpy(path, root, sizeof(path)) >= sizeof(path)) {
        return false;
    }
    char *const paths[] = { path, NULL };
    FTS *walk = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
    if (walk == NULL) {
        return false;
    }
    uint64_t total = 0;
    uint64_t count = 0;
    bool success = true;
    while (true) {
        errno = 0;
        FTSENT *entry = fts_read(walk);
        if (entry == NULL) {
            success = errno == 0 || (!strict && errno == ENOENT);
            break;
        }
        if (entry->fts_info == FTS_DNR || entry->fts_info == FTS_ERR || entry->fts_info == FTS_NS) {
            if (strict || entry->fts_errno != ENOENT) {
                success = false;
                break;
            }
            continue;
        }
        if (entry->fts_info == FTS_F) {
            total += (uint64_t)entry->fts_statp->st_size;
        }
        if (entry->fts_info != FTS_DP) {
            count++;
        }
    }
    fts_close(walk);
    *bytes = total;
    *entries = count;
    return success;
}

static bool outputWithinLimits(bool strict)
{
    uint64_t bytes = 0;
    uint64_t entries = 0;
    if (!treeBytes(outputRoot, strict, &bytes, &entries)) {
        return false;
    }
    return bytes <= sourceBytes + DiskLimit && entries <= sourceEntries + EntryLimit;
}

static void *watchdog(void *context)
{
    (void)context;
    for (unsigned tick = 1;; tick++) {
        usleep(50000);
        task_vm_info_data_t information;
        mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
        if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&information, &count) == KERN_SUCCESS && information.phys_footprint > MemoryLimit) {
            static const char message[] = "TelegramUpdateDelta: the memory limit was exceeded\n";
            write(STDERR_FILENO, message, sizeof(message) - 1);
            _exit(3);
        }
        if (tick % 5 == 0 && !outputWithinLimits(false)) {
            static const char message[] = "TelegramUpdateDelta: the disk limit was exceeded or the output can't be measured\n";
            write(STDERR_FILENO, message, sizeof(message) - 1);
            _exit(4);
        }
    }
    return NULL;
}

static void startWatchdog(const char *source)
{
    if (!treeBytes(source, true, &sourceBytes, &sourceEntries)) {
        deltaFail("can't measure the source app");
    }
    pthread_t thread;
    if (pthread_create(&thread, NULL, watchdog, NULL) != 0) {
        deltaFail("can't start the watchdog");
    }
    pthread_detach(thread);
}

static void checkDescriptor(int descriptor, bool folder, char *path)
{
    struct stat status;
    if (fstat(descriptor, &status) != 0) {
        failWith("descriptor %d is missing", descriptor);
    }
    mode_t type = status.st_mode & S_IFMT;
    if (folder ? type != S_IFDIR : (type != S_IFREG && type != S_IFIFO)) {
        failWith("descriptor %d is of the wrong type", descriptor);
    }
    if (folder && fcntl(descriptor, F_GETPATH, path) != 0) {
        failWith("can't resolve descriptor %d", descriptor);
    }
}

static bool safePathForProfile(const char *path)
{
    for (const char *cursor = path; *cursor; cursor++) {
        unsigned char character = (unsigned char)*cursor;
        if (character < 0x20 || character == 0x7F || character == '"' || character == '\\') {
            return false;
        }
    }
    return path[0] == '/';
}

static void enterSandbox(const char *sourceRoot)
{
    if (!safePathForProfile(sourceRoot) || !safePathForProfile(outputRoot)) {
        deltaFail("the folders can't be described to the sandbox");
    }
    char *profile = NULL;
    int length = asprintf(&profile,
        "(version 1)\n"
        "(deny default)\n"
        "(allow signal (target self))\n"
        "(allow file-read* (subpath \"%s\") (subpath \"%s\"))\n"
        "(allow file-write* (subpath \"%s\"))\n",
        sourceRoot, outputRoot, outputRoot);
    if (length < 0 || profile == NULL) {
        deltaFail("can't build the sandbox profile");
    }
    char *error = NULL;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    int status = sandbox_init(profile, 0, &error);
    if (status != 0) {
        fprintf(stderr, "TelegramUpdateDelta: can't enter the sandbox: %s\n", error ? error : "unknown error");
        sandbox_free_error(error);
        exit(1);
    }
#pragma clang diagnostic pop
    free(profile);
}

size_t deltaRead(uint8_t *bytes, size_t capacity)
{
    while (true) {
        ssize_t count = read(DeltaDescriptor, bytes, capacity);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count < 0) {
            failWith("can't read the delta: %s", strerror(errno));
        }
        if (count == 0) {
            close(DeltaDescriptor);
        }
        return (size_t)count;
    }
}

void deltaWasRead(void)
{
    TELEGRAM_UPDATE_DELTA_AFTER_READ();
}

bool deltaDigest(DeltaDigest style, const uint8_t *bytes, size_t offset, size_t length, uint8_t *output)
{
    if (length > UINT32_MAX) {
        return false;
    }
    switch (style) {
    case DeltaDigestSHA1:
        CC_SHA1(bytes + offset, (CC_LONG)length, output);
        return true;
    case DeltaDigestSHA256:
        CC_SHA256(bytes + offset, (CC_LONG)length, output);
        return true;
    case DeltaDigestSHA512:
        CC_SHA512(bytes + offset, (CC_LONG)length, output);
        return true;
    }
    return false;
}

static int compareTreeEntries(const FTSENT **first, const FTSENT **second)
{
    return strcoll((*first)->fts_name, (*second)->fts_name);
}

static int openRegular(const char *path)
{
    int descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (descriptor < 0) {
        return -1;
    }
    struct stat status;
    int flags = fcntl(descriptor, F_GETFL);
    if (fstat(descriptor, &status) != 0 || !S_ISREG(status.st_mode) || flags < 0 || fcntl(descriptor, F_SETFL, flags & ~O_NONBLOCK) != 0) {
        close(descriptor);
        return -1;
    }
    return descriptor;
}

static bool hashEntry(unsigned char *hash, const FTSENT *entry)
{
    if (entry->fts_info == FTS_SL) {
        char destination[MAXPATHLEN + 1];
        ssize_t length = readlink(entry->fts_path, destination, MAXPATHLEN);
        if (length < 0) {
            return false;
        }
        CC_SHA1(destination, (CC_LONG)length, hash);
        return true;
    }
    if (entry->fts_info == FTS_D) {
        memset(hash, 0xdd, CC_SHA1_DIGEST_LENGTH);
        return true;
    }
    if (entry->fts_info != FTS_F) {
        return false;
    }
    int descriptor = openRegular(entry->fts_path);
    if (descriptor < 0) {
        return false;
    }
    CC_SHA1_CTX context;
    CC_SHA1_Init(&context);
    static unsigned char buffer[1 << 20];
    bool success = true;
    while (true) {
        ssize_t count = read(descriptor, buffer, sizeof(buffer));
        if (count < 0) {
            success = false;
            break;
        }
        if (count == 0) {
            break;
        }
        CC_SHA1_Update(&context, buffer, (CC_LONG)count);
    }
    close(descriptor);
    CC_SHA1_Final(hash, &context);
    return success;
}

static bool appendFileSystemRepresentation(CC_SHA1_CTX *context, const char *relative)
{
    CFStringRef string = CFStringCreateWithBytes(kCFAllocatorDefault, (const UInt8 *)relative, (CFIndex)strlen(relative), kCFStringEncodingUTF8, false);
    if (string == NULL) {
        return false;
    }
    char representation[MAXPATHLEN * 4];
    Boolean converted = CFStringGetFileSystemRepresentation(string, representation, sizeof(representation));
    CFRelease(string);
    if (!converted) {
        return false;
    }
    CC_SHA1_Update(context, representation, (CC_LONG)strlen(representation));
    return true;
}

static bool hashOfTree(const char *root, uint8_t *output)
{
    char rootPath[MAXPATHLEN];
    if (strlcpy(rootPath, root, sizeof(rootPath)) >= sizeof(rootPath)) {
        return false;
    }
    char *const paths[] = { rootPath, NULL };
    FTS *walk = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, compareTreeEntries);
    if (walk == NULL) {
        return false;
    }
    size_t rootLength = strlen(rootPath);
    CC_SHA1_CTX context;
    CC_SHA1_Init(&context);
    bool success = true;
    while (true) {
        errno = 0;
        FTSENT *entry = fts_read(walk);
        if (entry == NULL) {
            success = errno == 0;
            break;
        }
        if (entry->fts_info != FTS_F && entry->fts_info != FTS_SL && entry->fts_info != FTS_D) {
            if (entry->fts_info == FTS_DNR || entry->fts_info == FTS_ERR || entry->fts_info == FTS_NS) {
                success = false;
                break;
            }
            continue;
        }
        if (strncmp(entry->fts_path, rootPath, rootLength) != 0) {
            success = false;
            break;
        }
        const char *relative = entry->fts_path + rootLength;
        if (relative[0] == '\0' || strcmp(relative, "/Icon\r") == 0) {
            continue;
        }
        unsigned char fileHash[CC_SHA1_DIGEST_LENGTH];
        if (!hashEntry(fileHash, entry)) {
            success = false;
            break;
        }
        CC_SHA1_Update(&context, fileHash, sizeof(fileHash));
        if (!appendFileSystemRepresentation(&context, relative)) {
            success = false;
            break;
        }
        uint16_t mode = entry->fts_statp->st_mode;
        if (entry->fts_info == FTS_SL) {
            mode = 0755;
        }
        uint16_t type = entry->fts_info;
        uint16_t permissions = mode & PERMISSION_FLAGS;
        CC_SHA1_Update(&context, &type, sizeof(type));
        CC_SHA1_Update(&context, &permissions, sizeof(permissions));
    }
    fts_close(walk);
    if (!success) {
        return false;
    }
    CC_SHA1_Final(output, &context);
    return true;
}

int deltaParentFolder(int root, const char *relative, bool *missing)
{
    *missing = false;
    int current = dup(root);
    if (current < 0) {
        return -1;
    }
    const char *component = relative;
    while (true) {
        const char *end = strchr(component, '/');
        if (end == NULL) {
            return current;
        }
        size_t length = (size_t)(end - component);
        char name[NAME_MAX + 1];
        if (length == 0 || length > NAME_MAX) {
            close(current);
            return -1;
        }
        memcpy(name, component, length);
        name[length] = '\0';
        int next = openat(current, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        int error = errno;
        close(current);
        if (next < 0) {
            *missing = error == ENOENT;
            return -1;
        }
        current = next;
        component = end + 1;
    }
}

static bool folderIsEmpty(const char *path)
{
    DIR *folder = opendir(path);
    if (folder == NULL) {
        return false;
    }
    bool empty = true;
    struct dirent *item;
    while ((item = readdir(folder)) != NULL) {
        if (strcmp(item->d_name, ".") != 0 && strcmp(item->d_name, "..") != 0) {
            empty = false;
            break;
        }
    }
    closedir(folder);
    return empty;
}

static int openFolderAt(int folder, const char *name)
{
    return openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
}

static int openRegularAt(int folder, const char *name, int flags)
{
    int descriptor = openat(folder, name, flags | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (descriptor < 0) {
        return -1;
    }
    struct stat status;
    int current = fcntl(descriptor, F_GETFL);
    if (fstat(descriptor, &status) != 0 || !S_ISREG(status.st_mode) || current < 0 || fcntl(descriptor, F_SETFL, current & ~O_NONBLOCK) != 0) {
        close(descriptor);
        return -1;
    }
    return descriptor;
}

static bool removeAt(int folder, const char *name, unsigned depth);

static bool removeTreeAt(int folder, const char *name, unsigned depth)
{
    if (depth > MAXPATHLEN / 2) {
        return false;
    }
    int descriptor = openFolderAt(folder, name);
    if (descriptor < 0) {
        return false;
    }
    DIR *listing = fdopendir(descriptor);
    if (listing == NULL) {
        close(descriptor);
        return false;
    }
    bool success = true;
    for (unsigned pass = 0; success; pass++) {
        if (pass > 1000) {
            success = false;
            break;
        }
        rewinddir(listing);
        bool found = false;
        struct dirent *item;
        while (success && (item = readdir(listing)) != NULL) {
            if (strcmp(item->d_name, ".") == 0 || strcmp(item->d_name, "..") == 0) {
                continue;
            }
            found = true;
            success = removeAt(dirfd(listing), item->d_name, depth + 1);
        }
        if (!found) {
            break;
        }
    }
    closedir(listing);
    return success && unlinkat(folder, name, AT_REMOVEDIR) == 0;
}

static bool removeAt(int folder, const char *name, unsigned depth)
{
    struct stat status;
    if (fstatat(folder, name, &status, AT_SYMLINK_NOFOLLOW) != 0) {
        return errno == ENOENT;
    }
    if (S_ISDIR(status.st_mode)) {
        return removeTreeAt(folder, name, depth);
    }
    return unlinkat(folder, name, 0) == 0;
}

static bool copyTreeAt(int sourceFolder, int destinationFolder, const char *name, unsigned depth)
{
    struct stat status;
    if (depth > MAXPATHLEN / 2 || fstatat(sourceFolder, name, &status, AT_SYMLINK_NOFOLLOW) != 0) {
        return false;
    }
    mode_t mode = status.st_mode & 07777;
    if (S_ISLNK(status.st_mode)) {
        char target[MAXPATHLEN + 1];
        ssize_t length = readlinkat(sourceFolder, name, target, MAXPATHLEN);
        if (length < 0) {
            return false;
        }
        target[length] = '\0';
        return symlinkat(target, destinationFolder, name) == 0;
    }
    if (S_ISREG(status.st_mode)) {
        int input = openRegularAt(sourceFolder, name, O_RDONLY);
        if (input < 0) {
            return false;
        }
        int output = openat(destinationFolder, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        bool success = output >= 0 && fcopyfile(input, output, NULL, COPYFILE_DATA) == 0 && fchmod(output, mode) == 0;
        close(input);
        if (output >= 0 && close(output) != 0) {
            success = false;
        }
        return success;
    }
    if (!S_ISDIR(status.st_mode) || mkdirat(destinationFolder, name, 0700) != 0) {
        return false;
    }
    int source = openFolderAt(sourceFolder, name);
    int destination = openFolderAt(destinationFolder, name);
    int listingDescriptor = source >= 0 ? dup(source) : -1;
    DIR *listing = listingDescriptor >= 0 ? fdopendir(listingDescriptor) : NULL;
    bool success = source >= 0 && destination >= 0 && listing != NULL;
    if (listing == NULL && listingDescriptor >= 0) {
        close(listingDescriptor);
    }
    struct dirent *item;
    while (success && (item = readdir(listing)) != NULL) {
        if (strcmp(item->d_name, ".") != 0 && strcmp(item->d_name, "..") != 0) {
            success = copyTreeAt(source, destination, item->d_name, depth + 1);
        }
    }
    if (listing != NULL) {
        closedir(listing);
    }
    if (success && fchmod(destination, mode) != 0) {
        success = false;
    }
    if (source >= 0) {
        close(source);
    }
    if (destination >= 0) {
        close(destination);
    }
    return success;
}

bool deltaCopySource(const char *name)
{
    if (clonefileat(SourceDescriptor, name, OutputDescriptor, name, CLONE_NOFOLLOW) == 0) {
        return true;
    }
    removeAt(OutputDescriptor, name, 0);
    return copyTreeAt(SourceDescriptor, OutputDescriptor, name, 0);
}

bool deltaChangePermissions(int folder, const char *name, mode_t requested)
{
    struct stat status;
    if (fstatat(folder, name, &status, AT_SYMLINK_NOFOLLOW) != 0 || (S_ISDIR(status.st_mode) && requested != 0755)) {
        return false;
    }
    mode_t mode = (status.st_mode & ~PERMISSION_FLAGS & 07777) | requested;
    if (S_ISLNK(status.st_mode)) {
        return fchmodat(folder, name, mode, AT_SYMLINK_NOFOLLOW) == 0;
    }
    int descriptor = S_ISDIR(status.st_mode) ? openFolderAt(folder, name) : openRegularAt(folder, name, O_RDONLY);
    if (descriptor < 0) {
        return false;
    }
    struct stat opened;
    bool success = fstat(descriptor, &opened) == 0 && (opened.st_mode & S_IFMT) == (status.st_mode & S_IFMT) && (S_ISDIR(opened.st_mode) || opened.st_nlink == 1) && fchmod(descriptor, mode) == 0;
    close(descriptor);
    return success;
}

int deltaOpenFile(int folder, const char *name, size_t *size, mode_t *mode)
{
    int descriptor = openRegularAt(folder, name, O_RDONLY);
    if (descriptor < 0) {
        return -1;
    }
    struct stat status;
    if (fstat(descriptor, &status) != 0 || status.st_size < 0 || (uint64_t)status.st_size > FileSizeLimit) {
        close(descriptor);
        return -1;
    }
    *size = (size_t)status.st_size;
    *mode = status.st_mode;
    return descriptor;
}

bool deltaReadFile(int descriptor, uint8_t *bytes, size_t length)
{
    size_t done = 0;
    while (done < length) {
        ssize_t count = read(descriptor, bytes + done, length - done);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            break;
        }
        done += (size_t)count;
    }
    return close(descriptor) == 0 && done == length;
}

bool deltaWrite(int descriptor, const uint8_t *bytes, size_t length)
{
    size_t done = 0;
    while (done < length) {
        ssize_t count = write(descriptor, bytes + done, length - done);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            return false;
        }
        done += (size_t)count;
    }
    return true;
}

bool deltaBeginPatched(int folder, const char *name, mode_t sourceMode, DeltaTemporary *temporary)
{
    struct stat status;
    if (fstatat(folder, name, &status, AT_SYMLINK_NOFOLLOW) == 0) {
        if (!S_ISREG(status.st_mode)) {
            return false;
        }
        temporary->mode = sourceMode & 0777;
    } else if (errno == ENOENT) {
        mode_t mask = umask(0);
        umask(mask);
        temporary->mode = 0666 & ~mask;
    } else {
        return false;
    }
    temporary->descriptor = -1;
    for (int attempt = 0; attempt < 16 && temporary->descriptor < 0; attempt++) {
        snprintf(temporary->name, sizeof(temporary->name), ".telegram-update-delta-%08x%08x", arc4random(), arc4random());
        temporary->descriptor = openat(folder, temporary->name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (temporary->descriptor < 0 && errno != EEXIST) {
            return false;
        }
    }
    return temporary->descriptor >= 0;
}

bool deltaFinishPatched(int folder, const char *name, DeltaTemporary *temporary, bool isComplete)
{
    bool success = isComplete && fchmod(temporary->descriptor, temporary->mode) == 0;
    if (close(temporary->descriptor) != 0) {
        success = false;
    }
    if (!success || renameat(folder, temporary->name, folder, name) != 0) {
        unlinkat(folder, temporary->name, 0);
        return false;
    }
    return true;
}

static bool writeNewFileAt(int folder, const char *name, const uint8_t *bytes, size_t length, mode_t mode)
{
    int descriptor = openat(folder, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (descriptor < 0) {
        return false;
    }
    bool success = deltaWrite(descriptor, bytes, length) && fchmod(descriptor, mode) == 0;
    return close(descriptor) == 0 && success;
}

static bool replaceableAt(int folder, const char *name)
{
    struct stat status;
    if (fstatat(folder, name, &status, AT_SYMLINK_NOFOLLOW) != 0) {
        return errno == ENOENT;
    }
    return !S_ISDIR(status.st_mode) && unlinkat(folder, name, 0) == 0;
}

bool deltaExtractFile(int folder, const char *name, const uint8_t *bytes, size_t length, mode_t mode)
{
    return replaceableAt(folder, name) && writeNewFileAt(folder, name, bytes, length, mode);
}

bool deltaExtractFolder(int folder, const char *name)
{
    struct stat status;
    if (fstatat(folder, name, &status, AT_SYMLINK_NOFOLLOW) == 0) {
        if (!S_ISDIR(status.st_mode) && (!removeAt(folder, name, 0) || mkdirat(folder, name, 0700) != 0)) {
            return false;
        }
    } else if (errno != ENOENT || mkdirat(folder, name, 0700) != 0) {
        return false;
    }
    int descriptor = openFolderAt(folder, name);
    bool changed = descriptor >= 0 && fchmod(descriptor, 0755) == 0;
    if (descriptor >= 0) {
        close(descriptor);
    }
    return changed;
}

bool deltaExtractLink(int folder, const char *name, const char *target)
{
    return replaceableAt(folder, name) && symlinkat(target, folder, name) == 0;
}

bool deltaRemove(int folder, const char *name)
{
    return removeAt(folder, name, 0);
}

bool deltaRemoveOutput(const char *name)
{
    return removeAt(OutputDescriptor, name, 0);
}

int deltaOpenSource(const char *name)
{
    return openFolderAt(SourceDescriptor, name);
}

int deltaOpenOutput(const char *name)
{
    return openFolderAt(OutputDescriptor, name);
}

void deltaClose(int descriptor)
{
    close(descriptor);
}

bool deltaHashSource(uint8_t *output)
{
    return hashOfTree(sourceApp, output);
}

bool deltaHashOutput(uint8_t *output)
{
    return hashOfTree(outputApp, output);
}

bool deltaOutputIsWithinLimits(void)
{
    return outputWithinLimits(true);
}

void deltaWillWrite(const char *relative)
{
    (void)relative;
    TELEGRAM_UPDATE_DELTA_BEFORE_WRITE(outputApp, relative);
}

void deltaStart(const char *name)
{
    char sourceRoot[MAXPATHLEN];
    checkDescriptor(DeltaDescriptor, false, NULL);
    checkDescriptor(SourceDescriptor, true, sourceRoot);
    checkDescriptor(OutputDescriptor, true, outputRoot);
    if (fchdir(OutputDescriptor) != 0) {
        deltaFail("can't enter the output folder");
    }
    limitResources();
    enterSandbox(sourceRoot);
    struct stat status;
    if (snprintf(sourceApp, sizeof(sourceApp), "%s/%s", sourceRoot, name) >= (int)sizeof(sourceApp) || lstat(sourceApp, &status) != 0 || !S_ISDIR(status.st_mode)) {
        deltaFail("the source app is missing");
    }
    if (snprintf(outputApp, sizeof(outputApp), "%s/%s", outputRoot, name) >= (int)sizeof(outputApp)) {
        deltaFail("the paths are too long");
    }
    if (!folderIsEmpty(outputRoot)) {
        deltaFail("the output folder is not empty");
    }
    startWatchdog(sourceApp);
}
