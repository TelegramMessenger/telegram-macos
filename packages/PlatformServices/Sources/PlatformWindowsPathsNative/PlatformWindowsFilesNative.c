#include "PlatformWindowsPathsNative.h"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winternl.h>
#include <stdlib.h>
#include <string.h>

NTSYSAPI NTSTATUS NTAPI NtFlushBuffersFileEx(HANDLE file, ULONG flags, PVOID parameters, ULONG size, PIO_STATUS_BLOCK status);

static const ULONG without_emptying_the_disk_cache = 2;

static bool write_all(HANDLE file, const char *bytes, size_t count) {
    while (count > 0) {
        DWORD written = 0;
        if (!WriteFile(file, bytes, count > MAXLONG ? MAXLONG : (DWORD)count, &written, NULL) || written == 0) {
            return false;
        }
        bytes += written;
        count -= written;
    }
    return true;
}

static bool flush(HANDLE file) {
    IO_STATUS_BLOCK status;
    return NT_SUCCESS(NtFlushBuffersFileEx(file, without_emptying_the_disk_cache, NULL, 0, &status));
}

static bool platform_windows_rename(void *file, const wchar_t *path) {
    size_t length = wcslen(path) * sizeof(wchar_t), size = sizeof(FILE_RENAME_INFO) + length;
    FILE_RENAME_INFO *info = calloc(1, size);
    if (info == NULL) {
        return false;
    }
    info->Flags = FILE_RENAME_FLAG_REPLACE_IF_EXISTS | FILE_RENAME_FLAG_POSIX_SEMANTICS;
    info->FileNameLength = (DWORD)length;
    memcpy(info->FileName, path, length);
    bool renamed = SetFileInformationByHandle(file, FileRenameInfoEx, info, (DWORD)size) || SetFileInformationByHandle(file, FileRenameInfo, info, (DWORD)size);
    free(info);
    return renamed;
}

static bool platform_windows_remove(void *file) {
    FILE_DISPOSITION_INFO unwanted = {.DeleteFile = TRUE};
    return SetFileInformationByHandle(file, FileDispositionInfo, &unwanted, sizeof(unwanted));
}

bool platform_windows_store(const void *bytes, size_t count, const wchar_t *unfinished, const wchar_t *path) {
    HANDLE file = CreateFileW(unfinished, GENERIC_WRITE | DELETE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
    if (file == INVALID_HANDLE_VALUE) {
        return false;
    }
    bool stored = write_all(file, bytes, count) && flush(file) && platform_windows_rename(file, path);
    if (!stored) {
        platform_windows_remove(file);
    }
    CloseHandle(file);
    return stored;
}
#endif
