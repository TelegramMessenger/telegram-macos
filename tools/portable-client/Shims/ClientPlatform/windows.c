#if defined(_WIN32)

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <dpapi.h>
#include <fcntl.h>
#include <io.h>
#include <shellapi.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#include "ClientPlatform.h"

HANDLE _dispatch_get_main_queue_handle_4CF(void);
void _dispatch_main_queue_callback_4CF(void *message);

static HANDLE ready;
static void (*notify)(void);

static DWORD WINAPI watch(LPVOID context) {
    (void)context;
    while (WaitForSingleObject(ready, INFINITE) == WAIT_OBJECT_0) {
        ResetEvent(ready);
        notify();
    }
    return 0;
}

void client_main_queue_watch(void (*signal)(void)) {
    notify = signal;
    ready = _dispatch_get_main_queue_handle_4CF();
    HANDLE thread = CreateThread(NULL, 0, watch, NULL, 0, NULL);
    if (thread != NULL) {
        CloseHandle(thread);
    }
}

void client_main_queue_drain(void) {
    _dispatch_main_queue_callback_4CF(NULL);
}

static void ignore_parameter(const wchar_t *expression, const wchar_t *function, const wchar_t *file, unsigned int line, uintptr_t reserved) {
    (void)expression, (void)function, (void)file, (void)line, (void)reserved;
}

void client_output_prepare(void) {
    _invalid_parameter_handler previous = _set_thread_local_invalid_parameter_handler(ignore_parameter);
    for (int descriptor = 1; descriptor <= 2; descriptor++) {
        HANDLE handle = (HANDLE)_get_osfhandle(descriptor);
        if (handle != NULL && (intptr_t)handle > 0 && GetFileType(handle) != FILE_TYPE_UNKNOWN) {
            continue;
        }
        int empty = _open("NUL", _O_WRONLY);
        if (empty >= 0 && empty != descriptor) {
            _dup2(empty, descriptor);
            _close(empty);
        }
    }
    _set_thread_local_invalid_parameter_handler(previous);
}

typedef int32_t (*ZoneFinder)(const wchar_t *key, int32_t length, const char *region, wchar_t *name, int32_t capacity, int32_t *status);

static const wchar_t *const missing_in_core_foundation[] = {
    L"Etc/UTC", L"Asia/Qyzylorda", L"America/Whitehorse", L"Europe/Volgograd", L"America/Mazatlan"
};

static BOOL find_zone(const wchar_t *key, wchar_t *name, int32_t capacity) {
    HMODULE library = GetModuleHandleW(L"_FoundationICU.dll");
    ZoneFinder find = library == NULL ? NULL : (ZoneFinder)(void *)GetProcAddress(library, "ucal_getTimeZoneIDForWindowsID");
    int32_t status = 0;
    int32_t length = find == NULL ? 0 : find(key, -1, NULL, name, capacity, &status);
    BOOL is_found = status <= 0 && length > 0 && length < capacity;
    for (size_t index = 0; is_found && index < sizeof(missing_in_core_foundation) / sizeof(*missing_in_core_foundation); index++) {
        is_found = wcscmp(name, missing_in_core_foundation[index]) != 0;
    }
    return is_found;
}

void client_time_zone_prepare(void (*read)(void)) {
    DYNAMIC_TIME_ZONE_INFORMATION zone;
    wchar_t name[64];
    DWORD season = GetDynamicTimeZoneInformation(&zone);
    if (season == TIME_ZONE_ID_INVALID || GetEnvironmentVariableW(L"TZ", NULL, 0) > 0) {
        return;
    }
    BOOL is_fixed = zone.DynamicDaylightTimeDisabled && zone.StandardDate.wMonth == 0;
    if (is_fixed || !(find_zone(zone.TimeZoneKeyName, name, 64) || find_zone(zone.StandardName, name, 64))) {
        LONG behind = zone.Bias + (season == TIME_ZONE_ID_DAYLIGHT ? zone.DaylightBias : zone.StandardBias);
        swprintf(name, 64, L"GMT%lc%02ld%02ld", behind > 0 ? L'-' : L'+', labs(behind) / 60, labs(behind) % 60);
    }
    SetEnvironmentVariableW(L"TZ", name);
    read();
    SetEnvironmentVariableW(L"TZ", NULL);
}

static int32_t take(BOOL done, DATA_BLOB output, uint8_t *result, int32_t capacity) {
    if (!done) {
        return -1;
    }
    int32_t count = output.cbData <= (DWORD)capacity ? (int32_t)output.cbData : -1;
    if (count > 0) {
        memcpy(result, output.pbData, (size_t)count);
    }
    SecureZeroMemory(output.pbData, output.cbData);
    LocalFree(output.pbData);
    return count;
}

int32_t client_protect(const uint8_t *data, int32_t count, uint8_t *result, int32_t capacity) {
    DATA_BLOB input = {(DWORD)count, (BYTE *)data};
    DATA_BLOB output = {0, NULL};
    return take(CryptProtectData(&input, NULL, NULL, NULL, NULL, CRYPTPROTECT_UI_FORBIDDEN, &output), output, result, capacity);
}

int32_t client_unprotect(const uint8_t *data, int32_t count, uint8_t *result, int32_t capacity) {
    DATA_BLOB input = {(DWORD)count, (BYTE *)data};
    DATA_BLOB output = {0, NULL};
    return take(CryptUnprotectData(&input, NULL, NULL, NULL, NULL, CRYPTPROTECT_UI_FORBIDDEN, &output), output, result, capacity);
}

bool client_shell_open(const uint16_t *target) {
    SHELLEXECUTEINFOW open = {.cbSize = sizeof(open), .fMask = SEE_MASK_FLAG_NO_UI, .lpVerb = L"open", .lpFile = (const wchar_t *)target, .nShow = SW_SHOWNORMAL};
    return ShellExecuteExW(&open);
}

static const wchar_t *const theme = L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";

int64_t client_light_theme(void) {
    DWORD value = 0, size = sizeof(value);
    return RegGetValueW(HKEY_CURRENT_USER, theme, L"AppsUseLightTheme", RRF_RT_REG_DWORD, NULL, &value, &size) == ERROR_SUCCESS ? (int64_t)value : -1;
}

static DWORD WINAPI follow(LPVOID context) {
    void (*changed)(void) = (void (*)(void))context;
    HKEY key = NULL;
    HANDLE event = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (event == NULL || RegOpenKeyExW(HKEY_CURRENT_USER, theme, 0, KEY_NOTIFY, &key) != ERROR_SUCCESS) {
        return 1;
    }
    while (RegNotifyChangeKeyValue(key, FALSE, REG_NOTIFY_CHANGE_LAST_SET, event, TRUE) == ERROR_SUCCESS) {
        changed();
        if (WaitForSingleObject(event, INFINITE) != WAIT_OBJECT_0) {
            break;
        }
    }
    return 0;
}

void client_theme_watch(void (*changed)(void)) {
    HANDLE thread = CreateThread(NULL, 0, follow, (LPVOID)changed, 0, NULL);
    if (thread != NULL) {
        CloseHandle(thread);
    }
}

#endif
