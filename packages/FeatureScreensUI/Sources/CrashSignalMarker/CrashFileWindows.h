#ifndef CrashFileWindows_h
#define CrashFileWindows_h

#include <windows.h>
#include <winternl.h>
#include <wchar.h>

enum { crashPathCapacity = 2048 };

typedef struct {
    wchar_t path[crashPathCapacity];
    UNICODE_STRING name;
} CrashFile;

static int prepareCrashFile(CrashFile *file, const char *path) {
    static wchar_t wide[crashPathCapacity], full[crashPathCapacity];
    DWORD length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, crashPathCapacity) == 0 ? 0 : GetFullPathNameW(wide, crashPathCapacity, full, NULL);
    if (length == 0 || length >= crashPathCapacity) {
        return 0;
    }
    int local = wcsncmp(full, L"\\\\", 2) != 0, verbatim = wcsncmp(full, L"\\\\?\\", 4) == 0;
    const wchar_t *prefix = local || verbatim ? L"\\??\\" : L"\\??\\UNC\\";
    const wchar_t *rest = full + (local ? 0 : verbatim ? 4 : 2);
    if (wcslen(prefix) + wcslen(rest) >= crashPathCapacity) {
        return 0;
    }
    wcscpy_s(file->path, crashPathCapacity, prefix);
    wcscat_s(file->path, crashPathCapacity, rest);
    RtlInitUnicodeString(&file->name, file->path);
    return 1;
}

static HANDLE openCrashFile(CrashFile *file) {
    HANDLE handle = NULL;
    IO_STATUS_BLOCK status;
    OBJECT_ATTRIBUTES attributes;
    InitializeObjectAttributes(&attributes, &file->name, OBJ_CASE_INSENSITIVE, NULL, NULL);
    NTSTATUS result = NtCreateFile(&handle, FILE_GENERIC_WRITE, &attributes, &status, NULL, FILE_ATTRIBUTE_NORMAL, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, FILE_OVERWRITE_IF, FILE_SYNCHRONOUS_IO_NONALERT | FILE_NON_DIRECTORY_FILE, NULL, 0);
    return result >= 0 ? handle : NULL;
}

#endif
