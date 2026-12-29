#ifdef _WIN32

#include "PortablePOSIX.h"

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winioctl.h>
#include <winternl.h>

#include <errno.h>
#include <fcntl.h>
#include <io.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

_Static_assert(sizeof(CRITICAL_SECTION) <= sizeof(pthread_mutex_t), "mutex storage");
_Static_assert(sizeof(CONDITION_VARIABLE) <= sizeof(pthread_cond_t), "condition storage");
_Static_assert(sizeof(SRWLOCK) <= sizeof(os_unfair_lock), "lock storage");

static int fail(DWORD error) {
    switch (error) {
        case ERROR_FILE_NOT_FOUND:
        case ERROR_PATH_NOT_FOUND:
        case ERROR_INVALID_NAME:
        case ERROR_BAD_PATHNAME:
            errno = ENOENT;
            break;
        case ERROR_ACCESS_DENIED:
        case ERROR_SHARING_VIOLATION:
            errno = EACCES;
            break;
        case ERROR_FILE_EXISTS:
        case ERROR_ALREADY_EXISTS:
            errno = EEXIST;
            break;
        case ERROR_LOCK_VIOLATION:
        case ERROR_IO_PENDING:
            errno = EWOULDBLOCK;
            break;
        case ERROR_DISK_FULL:
        case ERROR_HANDLE_DISK_FULL:
            errno = ENOSPC;
            break;
        case ERROR_DIR_NOT_EMPTY:
            errno = ENOTEMPTY;
            break;
        case ERROR_TOO_MANY_OPEN_FILES:
            errno = EMFILE;
            break;
        case ERROR_DIRECTORY:
            errno = ENOTDIR;
            break;
        case ERROR_NOT_ENOUGH_MEMORY:
        case ERROR_OUTOFMEMORY:
        case ERROR_NO_SYSTEM_RESOURCES:
        case ERROR_COMMITMENT_LIMIT:
            errno = ENOMEM;
            break;
        default:
            errno = EIO;
            break;
    }
    return -1;
}

int32_t posix_errno(int32_t system_error) {
    if (system_error == 0) {
        return 0;
    }
    fail((DWORD)system_error);
    return errno;
}

static wchar_t *widen(const char *path) {
    int count = MultiByteToWideChar(CP_UTF8, 0, path, -1, NULL, 0);
    if (count <= 0) {
        errno = EINVAL;
        return NULL;
    }
    wchar_t *source = malloc((size_t)count * sizeof(wchar_t));
    if (source == NULL) {
        return NULL;
    }
    MultiByteToWideChar(CP_UTF8, 0, path, -1, source, count);
    for (wchar_t *cursor = source; *cursor; cursor++) {
        if (*cursor == L'/') {
            *cursor = L'\\';
        }
    }
    if (source[0] == L'\\' && source[1] && source[2] == L':') {
        memmove(source, source + 1, (size_t)(count - 1) * sizeof(wchar_t));
    }
    DWORD size = GetFullPathNameW(source, 0, NULL, NULL);
    wchar_t *result = size == 0 ? NULL : malloc(((size_t)size + 6) * sizeof(wchar_t));
    if (result != NULL) {
        size_t prefix = 0;
        if (wcsncmp(source, L"\\\\", 2) != 0) {
            wcscpy(result, L"\\\\?\\");
            prefix = 4;
        } else if (size > MAX_PATH && source[2] != L'?') {
            wcscpy(result, L"\\\\?\\UNC");
            prefix = 6;
        }
        DWORD written = GetFullPathNameW(source, size, result + prefix, NULL);
        if (written == 0 || written >= size) {
            free(result);
            result = NULL;
            errno = EINVAL;
        } else if (prefix == 6) {
            result[6] = L'C';
        }
    }
    free(source);
    return result;
}

static void keep_errno(const wchar_t *expression, const wchar_t *function, const wchar_t *file, unsigned int line, uintptr_t reserved) {
    (void)expression, (void)function, (void)file, (void)line, (void)reserved;
}

static HANDLE handle_of(int32_t fd) {
    _invalid_parameter_handler previous = _set_thread_local_invalid_parameter_handler(keep_errno);
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    _set_thread_local_invalid_parameter_handler(previous);
    return handle;
}

int32_t posix_open(const char *path, int32_t flags, uint32_t mode) {
    (void)mode;
    wchar_t *wide = widen(path);
    if (wide == NULL) {
        return -1;
    }
    int32_t access_mode = flags & 3;
    DWORD access = access_mode == 0 ? GENERIC_READ : access_mode == 1 ? GENERIC_WRITE : GENERIC_READ | GENERIC_WRITE;
    if (flags & POSIX_O_APPEND) {
        access = (access & ~GENERIC_WRITE) | (FILE_GENERIC_WRITE & ~FILE_WRITE_DATA);
    }
    DWORD disposition = OPEN_EXISTING;
    if (flags & POSIX_O_CREAT) {
        disposition = flags & POSIX_O_EXCL ? CREATE_NEW : flags & POSIX_O_TRUNC ? CREATE_ALWAYS : OPEN_ALWAYS;
    } else if (flags & POSIX_O_TRUNC) {
        disposition = TRUNCATE_EXISTING;
    }
    HANDLE handle = CreateFileW(wide, access, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, disposition, FILE_ATTRIBUTE_NORMAL | FILE_FLAG_BACKUP_SEMANTICS, NULL);
    DWORD error = GetLastError();
    free(wide);
    if (handle == INVALID_HANDLE_VALUE) {
        return fail(error);
    }
    int descriptor = _open_osfhandle((intptr_t)handle, _O_BINARY | _O_NOINHERIT | (access_mode == 0 ? _O_RDONLY : 0) | (flags & POSIX_O_APPEND ? _O_APPEND : 0));
    if (descriptor < 0) {
        CloseHandle(handle);
    }
    return descriptor;
}

int32_t portable_close(int32_t fd) {
    _invalid_parameter_handler previous = _set_thread_local_invalid_parameter_handler(keep_errno);
    int32_t result = _close(fd);
    _set_thread_local_invalid_parameter_handler(previous);
    return result;
}

intptr_t posix_read(int32_t fd, void *data, intptr_t count) {
    if (count < 0) {
        errno = EINVAL;
        return -1;
    }
    if (count == 0) {
        return 0;
    }
    DWORD moved = 0;
    if (!ReadFile(handle_of(fd), data, (DWORD)(count > 0x40000000 ? 0x40000000 : count), &moved, NULL)) {
        DWORD error = GetLastError();
        return error == ERROR_HANDLE_EOF || error == ERROR_BROKEN_PIPE ? 0 : fail(error);
    }
    return moved;
}

intptr_t posix_write(int32_t fd, const void *data, intptr_t count) {
    if (count < 0) {
        errno = EINVAL;
        return -1;
    }
    if (count == 0) {
        return 0;
    }
    DWORD moved = 0;
    if (!WriteFile(handle_of(fd), data, (DWORD)(count > 0x40000000 ? 0x40000000 : count), &moved, NULL)) {
        return fail(GetLastError());
    }
    return moved;
}

static void leave_hole(HANDLE handle, int64_t position) {
    LARGE_INTEGER size;
    DWORD count;
    if (GetFileSizeEx(handle, &size) && position > size.QuadPart) {
        DeviceIoControl(handle, FSCTL_SET_SPARSE, NULL, 0, NULL, 0, &count, NULL);
    }
}

static intptr_t at_offset(int32_t fd, void *data, intptr_t count, int64_t offset, bool writing) {
    if (count < 0 || offset < 0) {
        errno = EINVAL;
        return -1;
    }
    if (count == 0) {
        return 0;
    }
    HANDLE handle = handle_of(fd);
    LARGE_INTEGER zero = {0};
    LARGE_INTEGER position;
    if (!SetFilePointerEx(handle, zero, &position, FILE_CURRENT)) {
        return fail(GetLastError());
    }
    if (writing) {
        leave_hole(handle, offset);
    }
    OVERLAPPED overlapped = {0};
    overlapped.Offset = (DWORD)offset;
    overlapped.OffsetHigh = (DWORD)(offset >> 32);
    DWORD chunk = (DWORD)(count > 0x40000000 ? 0x40000000 : count);
    DWORD moved = 0;
    BOOL done = writing ? WriteFile(handle, data, chunk, &moved, &overlapped) : ReadFile(handle, data, chunk, &moved, &overlapped);
    DWORD error = GetLastError();
    SetFilePointerEx(handle, position, NULL, FILE_BEGIN);
    if (!done) {
        return error == ERROR_HANDLE_EOF ? 0 : fail(error);
    }
    return moved;
}

intptr_t posix_pread(int32_t fd, void *data, intptr_t count, int64_t offset) {
    return at_offset(fd, data, count, offset, false);
}

intptr_t posix_pwrite(int32_t fd, const void *data, intptr_t count, int64_t offset) {
    return at_offset(fd, (void *)data, count, offset, true);
}

int64_t posix_lseek(int32_t fd, int64_t offset, int32_t whence) {
    LARGE_INTEGER distance = {.QuadPart = offset};
    LARGE_INTEGER position;
    if (!SetFilePointerEx(handle_of(fd), distance, &position, (DWORD)whence)) {
        return fail(GetLastError());
    }
    leave_hole(handle_of(fd), position.QuadPart);
    return position.QuadPart;
}

int32_t posix_ftruncate(int32_t fd, int64_t size) {
    FILE_END_OF_FILE_INFO info = {.EndOfFile = {.QuadPart = size}};
    leave_hole(handle_of(fd), size);
    return SetFileInformationByHandle(handle_of(fd), FileEndOfFileInfo, &info, sizeof(info)) ? 0 : fail(GetLastError());
}

NTSYSAPI NTSTATUS NTAPI NtFlushBuffersFileEx(HANDLE file, ULONG flags, PVOID parameters, ULONG size, PIO_STATUS_BLOCK status);

static const ULONG without_emptying_the_disk_cache = 2;

static int32_t empty_the_disk_cache(HANDLE handle) {
    if (FlushFileBuffers(handle)) {
        return 0;
    }
    DWORD error = GetLastError();
    HANDLE writable = error == ERROR_ACCESS_DENIED ? ReOpenFile(handle, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, FILE_FLAG_BACKUP_SEMANTICS) : INVALID_HANDLE_VALUE;
    if (writable == INVALID_HANDLE_VALUE) {
        return fail(error);
    }
    BOOL done = FlushFileBuffers(writable);
    error = GetLastError();
    CloseHandle(writable);
    return done ? 0 : fail(error);
}

int32_t posix_fsync(int32_t fd) {
    IO_STATUS_BLOCK status;
    HANDLE handle = handle_of(fd);
    return NT_SUCCESS(NtFlushBuffersFileEx(handle, without_emptying_the_disk_cache, NULL, 0, &status)) ? 0 : empty_the_disk_cache(handle);
}

int32_t posix_fcntl(int32_t fd, int32_t command, int32_t value) {
    (void)value;
    if (command == POSIX_F_FULLFSYNC) {
        return empty_the_disk_cache(handle_of(fd));
    }
    return GetFileType(handle_of(fd)) == FILE_TYPE_UNKNOWN ? fail(GetLastError()) : 0;
}

int32_t posix_getpath(int32_t fd, void *path) {
    wchar_t wide[1024];
    DWORD count = GetFinalPathNameByHandleW(handle_of(fd), wide, 1024, FILE_NAME_NORMALIZED);
    if (count == 0) {
        return fail(GetLastError());
    }
    if (count >= 1024) {
        errno = ENAMETOOLONG;
        return -1;
    }
    wchar_t *start = wcsncmp(wide, L"\\\\?\\", 4) == 0 ? wide + 4 : wide;
    return WideCharToMultiByte(CP_UTF8, 0, start, -1, path, 1024, NULL, NULL) > 0 ? 0 : fail(GetLastError());
}

int32_t posix_flock(int32_t fd, int32_t operation) {
    OVERLAPPED overlapped = {.OffsetHigh = 0x7fffffff};
    if (operation & POSIX_LOCK_UN) {
        return UnlockFileEx(handle_of(fd), 0, 1, 0, &overlapped) ? 0 : fail(GetLastError());
    }
    DWORD flags = (operation & POSIX_LOCK_EX ? LOCKFILE_EXCLUSIVE_LOCK : 0) | (operation & POSIX_LOCK_NB ? LOCKFILE_FAIL_IMMEDIATELY : 0);
    return LockFileEx(handle_of(fd), flags, 0, 1, 0, &overlapped) ? 0 : fail(GetLastError());
}

static struct posix_timespec timespec_of(int64_t ticks) {
    ticks -= 116444736000000000LL;
    struct posix_timespec result = {.tv_sec = ticks / 10000000, .tv_nsec = (ticks % 10000000) * 100};
    return result;
}

static int32_t describe(HANDLE handle, struct posix_stat *value) {
    BY_HANDLE_FILE_INFORMATION info;
    FILE_BASIC_INFO basic;
    FILE_STANDARD_INFO standard;
    if (!GetFileInformationByHandle(handle, &info) || !GetFileInformationByHandleEx(handle, FileBasicInfo, &basic, sizeof(basic)) || !GetFileInformationByHandleEx(handle, FileStandardInfo, &standard, sizeof(standard))) {
        return fail(GetLastError());
    }
    memset(value, 0, sizeof(*value));
    value->st_dev = info.dwVolumeSerialNumber;
    value->st_ino = ((uint64_t)info.nFileIndexHigh << 32) | info.nFileIndexLow;
    value->st_nlink = info.nNumberOfLinks;
    value->st_size = standard.EndOfFile.QuadPart;
    value->st_blksize = 512;
    value->st_blocks = (standard.AllocationSize.QuadPart + 511) / 512;
    value->st_atimespec = timespec_of(basic.LastAccessTime.QuadPart);
    value->st_mtimespec = timespec_of(basic.LastWriteTime.QuadPart);
    value->st_ctimespec = timespec_of(basic.ChangeTime.QuadPart);
    value->st_birthtimespec = timespec_of(basic.CreationTime.QuadPart);
    uint32_t type = info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT ? POSIX_S_IFLNK : info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY ? POSIX_S_IFDIR : POSIX_S_IFREG;
    value->st_mode = type | (info.dwFileAttributes & FILE_ATTRIBUTE_READONLY ? POSIX_S_IRUSR : POSIX_S_IRUSR | POSIX_S_IWUSR) | (type == POSIX_S_IFDIR ? POSIX_S_IXUSR : 0);
    return 0;
}

static HANDLE open_attributes(const char *path, DWORD access, DWORD flags) {
    wchar_t *wide = widen(path);
    if (wide == NULL) {
        return INVALID_HANDLE_VALUE;
    }
    HANDLE handle = CreateFileW(wide, access, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | flags, NULL);
    if (handle == INVALID_HANDLE_VALUE) {
        fail(GetLastError());
    }
    free(wide);
    return handle;
}

static int32_t describe_path(const char *path, struct posix_stat *value, DWORD flags) {
    HANDLE handle = open_attributes(path, FILE_READ_ATTRIBUTES, flags);
    if (handle == INVALID_HANDLE_VALUE) {
        return -1;
    }
    int32_t result = describe(handle, value);
    CloseHandle(handle);
    return result;
}

int32_t posix_statPath(const char *path, struct posix_stat *value) {
    return describe_path(path, value, 0);
}

int32_t posix_lstat(const char *path, struct posix_stat *value) {
    return describe_path(path, value, FILE_FLAG_OPEN_REPARSE_POINT);
}

int32_t posix_fstat(int32_t fd, struct posix_stat *value) {
    return describe(handle_of(fd), value);
}

int32_t posix_statfsPath(const char *path, struct posix_statfs *value) {
    wchar_t *wide = widen(path);
    if (wide == NULL) {
        return -1;
    }
    ULARGE_INTEGER available;
    ULARGE_INTEGER total;
    ULARGE_INTEGER remaining;
    BOOL done = GetDiskFreeSpaceExW(wide, &available, &total, &remaining);
    DWORD error = GetLastError();
    wchar_t volume[MAX_PATH];
    value->f_flags = GetVolumePathNameW(wide, volume, MAX_PATH) && GetDriveTypeW(volume) != DRIVE_REMOTE ? POSIX_MNT_LOCAL : 0;
    free(wide);
    if (!done) {
        return fail(error);
    }
    value->f_bsize = 4096;
    value->f_blocks = total.QuadPart / 4096;
    value->f_bavail = available.QuadPart / 4096;
    value->f_bfree = remaining.QuadPart / 4096;
    return 0;
}

static BOOL lacks_posix_semantics(DWORD error) {
    return error == ERROR_INVALID_PARAMETER || error == ERROR_NOT_SUPPORTED || error == ERROR_INVALID_FUNCTION;
}

static BOOL delete_handle(HANDLE handle) {
    FILE_DISPOSITION_INFO info = {.DeleteFile = TRUE};
    return SetFileInformationByHandle(handle, FileDispositionInfo, &info, sizeof(info));
}

static BOOL delete_read_only(HANDLE handle, const char *path) {
    if (posix_chmod(path, POSIX_S_IRUSR | POSIX_S_IWUSR) != 0) {
        return FALSE;
    }
    BOOL done = delete_handle(handle);
    if (!done) {
        posix_chmod(path, POSIX_S_IRUSR);
    }
    return done;
}

int32_t posix_unlink(const char *path) {
    HANDLE handle = open_attributes(path, DELETE, FILE_FLAG_OPEN_REPARSE_POINT);
    if (handle == INVALID_HANDLE_VALUE) {
        return -1;
    }
    FILE_DISPOSITION_INFO_EX info = {.Flags = FILE_DISPOSITION_FLAG_DELETE | FILE_DISPOSITION_FLAG_POSIX_SEMANTICS | FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE};
    BOOL done = SetFileInformationByHandle(handle, FileDispositionInfoEx, &info, sizeof(info));
    DWORD error = GetLastError();
    if (!done && lacks_posix_semantics(error)) {
        done = delete_handle(handle);
        error = GetLastError();
        struct posix_stat value;
        if (!done && error == ERROR_ACCESS_DENIED && posix_lstat(path, &value) == 0 && !(value.st_mode & POSIX_S_IWUSR)) {
            done = delete_read_only(handle, path);
        }
    }
    CloseHandle(handle);
    return done ? 0 : fail(error);
}

int32_t posix_rename(const char *from, const char *to) {
    wchar_t *target = widen(to);
    if (target == NULL) {
        return -1;
    }
    HANDLE handle = open_attributes(from, DELETE, FILE_FLAG_OPEN_REPARSE_POINT);
    if (handle == INVALID_HANDLE_VALUE) {
        free(target);
        return -1;
    }
    size_t bytes = wcslen(target) * sizeof(wchar_t);
    size_t size = sizeof(FILE_RENAME_INFO) + bytes;
    FILE_RENAME_INFO *info = calloc(1, size);
    BOOL done = FALSE;
    DWORD error = ERROR_NOT_ENOUGH_MEMORY;
    if (info != NULL) {
        info->Flags = FILE_RENAME_FLAG_REPLACE_IF_EXISTS | FILE_RENAME_FLAG_POSIX_SEMANTICS;
        info->FileNameLength = (DWORD)bytes;
        memcpy(info->FileName, target, bytes);
        done = SetFileInformationByHandle(handle, FileRenameInfoEx, info, (DWORD)size);
        error = GetLastError();
        if (!done && lacks_posix_semantics(error)) {
            info->Flags = 0;
            FILE_STANDARD_INFO source;
            info->ReplaceIfExists = GetFileInformationByHandleEx(handle, FileStandardInfo, &source, sizeof(source)) && !source.Directory;
            done = SetFileInformationByHandle(handle, FileRenameInfo, info, (DWORD)size);
            error = GetLastError();
        }
        free(info);
    }
    CloseHandle(handle);
    free(target);
    return done ? 0 : fail(error);
}

static int32_t with_path(const char *path, BOOL (*action)(const wchar_t *path)) {
    wchar_t *wide = widen(path);
    if (wide == NULL) {
        return -1;
    }
    BOOL done = action(wide);
    DWORD error = GetLastError();
    free(wide);
    return done ? 0 : fail(error);
}

static BOOL create_directory(const wchar_t *path) {
    return CreateDirectoryW(path, NULL);
}

static BOOL remove_directory(const wchar_t *path) {
    return RemoveDirectoryW(path);
}

int32_t posix_link(const char *from, const char *to) {
    wchar_t *source = widen(from);
    wchar_t *target = widen(to);
    BOOL done = source != NULL && target != NULL && CreateHardLinkW(target, source, NULL);
    DWORD error = GetLastError();
    free(source);
    free(target);
    return done ? 0 : fail(error);
}

int32_t posix_mkdir(const char *path, uint32_t mode) {
    (void)mode;
    return with_path(path, create_directory);
}

int32_t posix_rmdir(const char *path) {
    return with_path(path, remove_directory);
}

int32_t posix_chmod(const char *path, uint32_t mode) {
    wchar_t *wide = widen(path);
    if (wide == NULL) {
        return -1;
    }
    DWORD attributes = GetFileAttributesW(wide);
    BOOL done = attributes != INVALID_FILE_ATTRIBUTES;
    if (done && !(attributes & FILE_ATTRIBUTE_DIRECTORY)) {
        done = SetFileAttributesW(wide, mode & POSIX_S_IWUSR ? attributes & ~(DWORD)FILE_ATTRIBUTE_READONLY : attributes | FILE_ATTRIBUTE_READONLY);
    }
    DWORD error = GetLastError();
    free(wide);
    return done ? 0 : fail(error);
}

int32_t posix_utime(const char *path, const struct posix_utimbuf *times) {
    HANDLE handle = open_attributes(path, FILE_WRITE_ATTRIBUTES, 0);
    if (handle == INVALID_HANDLE_VALUE) {
        return -1;
    }
    FILETIME accessed;
    FILETIME modified;
    GetSystemTimeAsFileTime(&accessed);
    modified = accessed;
    if (times != NULL) {
        ULARGE_INTEGER value = {.QuadPart = (ULONGLONG)times->actime * 10000000ULL + 116444736000000000ULL};
        accessed = (FILETIME){.dwLowDateTime = value.LowPart, .dwHighDateTime = value.HighPart};
        value.QuadPart = (ULONGLONG)times->modtime * 10000000ULL + 116444736000000000ULL;
        modified = (FILETIME){.dwLowDateTime = value.LowPart, .dwHighDateTime = value.HighPart};
    }
    BOOL done = SetFileTime(handle, NULL, &accessed, &modified);
    DWORD error = GetLastError();
    CloseHandle(handle);
    return done ? 0 : fail(error);
}

void posix_usleep(uint32_t microseconds) {
    Sleep((microseconds + 999) / 1000);
}

struct listing {
    HANDLE handle;
    WIN32_FIND_DATAW data;
    bool pending;
    struct posix_dirent entry;
};

struct posix_DIR *posix_opendir(const char *path) {
    wchar_t *wide = widen(path);
    if (wide == NULL) {
        return NULL;
    }
    size_t length = wcslen(wide);
    wchar_t *pattern = malloc((length + 3) * sizeof(wchar_t));
    struct listing *listing = calloc(1, sizeof(struct listing));
    struct posix_DIR *directory = calloc(1, sizeof(struct posix_DIR));
    if (pattern == NULL || listing == NULL || directory == NULL) {
        free(wide);
        free(pattern);
        free(listing);
        free(directory);
        return NULL;
    }
    wcscpy(pattern, wide);
    wcscpy(pattern + length, length > 0 && wide[length - 1] == L'\\' ? L"*" : L"\\*");
    listing->handle = FindFirstFileExW(pattern, FindExInfoBasic, &listing->data, FindExSearchNameMatch, NULL, FIND_FIRST_EX_LARGE_FETCH);
    DWORD error = GetLastError();
    free(wide);
    free(pattern);
    if (listing->handle == INVALID_HANDLE_VALUE) {
        free(listing);
        free(directory);
        fail(error == ERROR_FILE_NOT_FOUND ? ERROR_PATH_NOT_FOUND : error);
        return NULL;
    }
    listing->pending = true;
    directory->state = listing;
    return directory;
}

struct posix_dirent *posix_readdir(struct posix_DIR *directory) {
    struct listing *listing = directory->state;
    if (!listing->pending && !FindNextFileW(listing->handle, &listing->data)) {
        DWORD error = GetLastError();
        if (error != ERROR_NO_MORE_FILES) {
            fail(error);
        }
        return NULL;
    }
    listing->pending = false;
    int count = WideCharToMultiByte(CP_UTF8, 0, listing->data.cFileName, -1, listing->entry.d_name, sizeof(listing->entry.d_name), NULL, NULL);
    listing->entry.d_namlen = (uint16_t)(count > 0 ? count - 1 : 0);
    listing->entry.d_type = listing->data.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT ? POSIX_DT_LNK : listing->data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY ? POSIX_DT_DIR : POSIX_DT_REG;
    return &listing->entry;
}

int32_t posix_closedir(struct posix_DIR *directory) {
    struct listing *listing = directory->state;
    FindClose(listing->handle);
    free(listing);
    free(directory);
    return 0;
}

time_t posix_time(time_t *value) {
    int64_t now = _time64(NULL);
    if (value != NULL) {
        *value = now;
    }
    return now;
}

int32_t posix_gettimeofday(struct posix_timeval *value, void *zone) {
    (void)zone;
    FILETIME time;
    GetSystemTimePreciseAsFileTime(&time);
    struct posix_timespec now = timespec_of(((int64_t)time.dwHighDateTime << 32) | time.dwLowDateTime);
    value->tv_sec = now.tv_sec;
    value->tv_usec = now.tv_nsec / 1000;
    return 0;
}

static struct posix_tm *convert(const struct tm *source, struct posix_tm *value) {
    *value = (struct posix_tm){source->tm_sec, source->tm_min, source->tm_hour, source->tm_mday, source->tm_mon, source->tm_year, source->tm_wday, source->tm_yday, source->tm_isdst};
    return value;
}

struct posix_tm *posix_localtime_r(const time_t *time, struct posix_tm *value) {
    struct tm result;
    return _localtime64_s(&result, time) == 0 ? convert(&result, value) : NULL;
}

struct posix_tm *posix_gmtime_r(const time_t *time, struct posix_tm *value) {
    struct tm result;
    return _gmtime64_s(&result, time) == 0 ? convert(&result, value) : NULL;
}

time_t posix_timegm(struct posix_tm *value) {
    struct tm source = {value->tm_sec, value->tm_min, value->tm_hour, value->tm_mday, value->tm_mon, value->tm_year, value->tm_wday, value->tm_yday, 0};
    int64_t result = _mkgmtime64(&source);
    convert(&source, value);
    return result;
}

uint32_t posix_getuid(void) { return 0; }

int64_t posix_process_start(int32_t process) {
    HANDLE handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)process);
    if (handle == NULL) {
        return 0;
    }
    FILETIME created;
    FILETIME exited;
    FILETIME kernel;
    FILETIME user;
    DWORD code = 0;
    bool alive = GetProcessTimes(handle, &created, &exited, &kernel, &user) && GetExitCodeProcess(handle, &code) && code == STILL_ACTIVE;
    CloseHandle(handle);
    return alive ? (int64_t)((((uint64_t)created.dwHighDateTime << 32) | created.dwLowDateTime) / 10) : 0;
}

int64_t posix_boot_identity(void) {
    LARGE_INTEGER times[6] = {0};
    if (!NT_SUCCESS(NtQuerySystemInformation(SystemTimeOfDayInformation, times, sizeof(times), NULL))) {
        return 0;
    }
    return times[0].QuadPart / 10000000;
}

int32_t posix_getpid(void) {
    return (int32_t)GetCurrentProcessId();
}

void os_unfair_lock_lock(os_unfair_lock *lock) {
    AcquireSRWLockExclusive((SRWLOCK *)lock);
}

void os_unfair_lock_unlock(os_unfair_lock *lock) {
    ReleaseSRWLockExclusive((SRWLOCK *)lock);
}

int32_t pthread_mutexattr_init(pthread_mutexattr_t *value) {
    value->type = 0;
    return 0;
}

int32_t pthread_mutexattr_settype(pthread_mutexattr_t *value, int32_t type) {
    value->type = type;
    return 0;
}

int32_t pthread_mutexattr_destroy(pthread_mutexattr_t *value) {
    (void)value;
    return 0;
}

int32_t pthread_mutex_init(pthread_mutex_t *mutex, const pthread_mutexattr_t *attributes) {
    (void)attributes;
    InitializeCriticalSectionEx((CRITICAL_SECTION *)mutex, 2000, CRITICAL_SECTION_NO_DEBUG_INFO);
    return 0;
}

int32_t pthread_mutex_destroy(pthread_mutex_t *mutex) {
    DeleteCriticalSection((CRITICAL_SECTION *)mutex);
    return 0;
}

int32_t pthread_mutex_lock(pthread_mutex_t *mutex) {
    EnterCriticalSection((CRITICAL_SECTION *)mutex);
    return 0;
}

int32_t pthread_mutex_trylock(pthread_mutex_t *mutex) {
    return TryEnterCriticalSection((CRITICAL_SECTION *)mutex) ? 0 : EBUSY;
}

int32_t pthread_mutex_unlock(pthread_mutex_t *mutex) {
    LeaveCriticalSection((CRITICAL_SECTION *)mutex);
    return 0;
}

int32_t pthread_cond_init(pthread_cond_t *condition, const void *attributes) {
    (void)attributes;
    InitializeConditionVariable((CONDITION_VARIABLE *)condition);
    return 0;
}

int32_t pthread_cond_destroy(pthread_cond_t *condition) {
    (void)condition;
    return 0;
}

int32_t pthread_cond_wait(pthread_cond_t *condition, pthread_mutex_t *mutex) {
    return SleepConditionVariableCS((CONDITION_VARIABLE *)condition, (CRITICAL_SECTION *)mutex, INFINITE) ? 0 : EINVAL;
}

int32_t pthread_cond_signal(pthread_cond_t *condition) {
    WakeConditionVariable((CONDITION_VARIABLE *)condition);
    return 0;
}

int32_t pthread_cond_broadcast(pthread_cond_t *condition) {
    WakeAllConditionVariable((CONDITION_VARIABLE *)condition);
    return 0;
}

pthread_t pthread_self(void) {
    return GetCurrentThreadId();
}

int32_t pthread_equal(pthread_t a, pthread_t b) {
    return a == b;
}

uint64_t posix_clock_nanoseconds(int32_t clock) {
    if (clock == POSIX_CLOCK_REALTIME) {
        FILETIME now;
        GetSystemTimePreciseAsFileTime(&now);
        uint64_t ticks = ((uint64_t)now.dwHighDateTime << 32) | now.dwLowDateTime;
        return (ticks - 116444736000000000ULL) * 100;
    }
    LARGE_INTEGER frequency;
    LARGE_INTEGER counter;
    QueryPerformanceFrequency(&frequency);
    QueryPerformanceCounter(&counter);
    uint64_t rate = (uint64_t)frequency.QuadPart;
    uint64_t value = (uint64_t)counter.QuadPart;
    return value / rate * 1000000000 + value % rate * 1000000000 / rate;
}

void posix_throttle_disk(void) {
    SetThreadPriority(GetCurrentThread(), THREAD_MODE_BACKGROUND_BEGIN);
}

#endif
