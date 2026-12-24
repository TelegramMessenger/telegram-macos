#if defined(_WIN32)

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winsock2.h>
#include <ws2ipdef.h>
#include <appmodel.h>
#include <dpapi.h>
#include <fcntl.h>
#include <io.h>
#include <iphlpapi.h>
#include <shellapi.h>
#include <shlobj.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wctype.h>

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

enum { instance_limit = 65536, path_limit = 4096 };

static HANDLE instance;
static uint8_t sealed[instance_limit];
static char handed[instance_limit];
static void (*deliver)(const char *message);

static DWORD WINAPI attend(LPVOID context) {
    (void)context;
    while (ConnectNamedPipe(instance, NULL) || GetLastError() == ERROR_PIPE_CONNECTED) {
        DWORD count = 0;
        if (ReadFile(instance, sealed, sizeof(sealed), &count, NULL)) {
            int32_t length = client_unprotect(sealed, (int32_t)count, (uint8_t *)handed, sizeof(handed));
            if (length > 0 && handed[length - 1] == 0) {
                deliver(handed);
                WriteFile(instance, "", 1, &count, NULL);
                FlushFileBuffers(instance);
            }
        }
        DisconnectNamedPipe(instance);
    }
    return 0;
}

bool client_instance(const char *folder, const char *message, void (*received)(const char *message)) {
    static wchar_t given[path_limit], full[path_limit];
    wchar_t name[64];
    uint64_t hash = 14695981039346656037u;
    int32_t size = (int32_t)strnlen(message, instance_limit) + 1;
    if (size > instance_limit || MultiByteToWideChar(CP_UTF8, 0, folder, -1, given, path_limit) == 0) {
        return false;
    }
    DWORD length = GetFullPathNameW(given, path_limit, full, NULL);
    if (length == 0 || length >= path_limit) {
        return false;
    }
    for (DWORD index = 0; index < length; index++) {
        hash = (hash ^ towlower(full[index])) * 1099511628211u;
    }
    swprintf(name, 64, L"\\\\.\\pipe\\TelegramPortable-%016llx", hash);
    HANDLE pipe = CreateNamedPipeW(name, PIPE_ACCESS_DUPLEX | FILE_FLAG_FIRST_PIPE_INSTANCE, PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_REJECT_REMOTE_CLIENTS, 1, 1, instance_limit, 0, NULL);
    if (pipe != INVALID_HANDLE_VALUE) {
        instance = pipe;
        deliver = received;
        HANDLE thread = CreateThread(NULL, 0, attend, NULL, 0, NULL);
        if (thread != NULL) {
            CloseHandle(thread);
        } else {
            CloseHandle(pipe);
            instance = INVALID_HANDLE_VALUE;
        }
        return false;
    }
    char answer;
    DWORD count = 0;
    static uint8_t letter[instance_limit];
    int32_t protected = client_protect((const uint8_t *)message, size, letter, sizeof(letter));
    AllowSetForegroundWindow(ASFW_ANY);
    return protected > 0 && CallNamedPipeW(name, letter, (DWORD)protected, &answer, 1, &count, 2000) && count == 1;
}

bool client_shell_open(const uint16_t *target) {
    SHELLEXECUTEINFOW open = {.cbSize = sizeof(open), .fMask = SEE_MASK_FLAG_NO_UI, .lpVerb = L"open", .lpFile = (const wchar_t *)target, .nShow = SW_SHOWNORMAL};
    return ShellExecuteExW(&open);
}

int64_t client_clipboard_bitmap(uint8_t *bytes, int64_t capacity) {
    HANDLE bitmap = GetClipboardData(CF_DIB);
    int64_t size = bitmap == NULL ? 0 : (int64_t)GlobalSize(bitmap);
    if (size == 0 || size > capacity) {
        return size;
    }
    const void *pixels = GlobalLock(bitmap);
    if (pixels == NULL) {
        return 0;
    }
    memcpy(bytes, pixels, (size_t)size);
    GlobalUnlock(bitmap);
    return size;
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
    if (event == NULL) {
        return 1;
    }
    if (RegOpenKeyExW(HKEY_CURRENT_USER, theme, 0, KEY_NOTIFY, &key) != ERROR_SUCCESS) {
        CloseHandle(event);
        return 1;
    }
    while (RegNotifyChangeKeyValue(key, FALSE, REG_NOTIFY_CHANGE_LAST_SET, event, TRUE) == ERROR_SUCCESS) {
        changed();
        if (WaitForSingleObject(event, INFINITE) != WAIT_OBJECT_0) {
            break;
        }
    }
    RegCloseKey(key);
    CloseHandle(event);
    return 0;
}

void client_theme_watch(void (*changed)(void)) {
    HANDLE thread = CreateThread(NULL, 0, follow, (LPVOID)changed, 0, NULL);
    if (thread != NULL) {
        CloseHandle(thread);
    }
}

typedef DWORD(WINAPI *NetworkReader)(NL_NETWORK_CONNECTIVITY_HINT *hint);
typedef DWORD(WINAPI *NetworkWatcher)(PNETWORK_CONNECTIVITY_HINT_CHANGE_CALLBACK changed, PVOID context, BOOLEAN at_once, PHANDLE watch);
typedef DWORD(WINAPI *AddressWatcher)(ADDRESS_FAMILY family, PUNICAST_IPADDRESS_CHANGE_CALLBACK changed, PVOID context, BOOLEAN at_once, PHANDLE watch);

static NetworkReader network_reader;
static NetworkWatcher network_watcher;
static AddressWatcher address_watcher;

static BOOL CALLBACK find_network(PINIT_ONCE once, PVOID parameter, PVOID *context) {
    (void)once, (void)parameter, (void)context;
    HMODULE library = LoadLibraryExW(L"iphlpapi.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (library != NULL) {
        network_reader = (NetworkReader)(void *)GetProcAddress(library, "GetNetworkConnectivityHint");
        network_watcher = (NetworkWatcher)(void *)GetProcAddress(library, "NotifyNetworkConnectivityHintChange");
        address_watcher = (AddressWatcher)(void *)GetProcAddress(library, "NotifyUnicastIpAddressChange");
    }
    return TRUE;
}

static void prepare_network(void) {
    static INIT_ONCE once = INIT_ONCE_STATIC_INIT;
    InitOnceExecuteOnce(&once, find_network, NULL, NULL);
}

bool client_network_read(uint32_t *connectivity, uint32_t *cost) {
    enum { local = 0x20, internet = 0x40, fixed = 0x2, variable = 0x4, over_limit = 0x10000, roaming = 0x40000 };
    NL_NETWORK_CONNECTIVITY_HINT hint;
    prepare_network();
    if (network_reader == NULL || network_reader(&hint) != NO_ERROR) {
        return false;
    }
    *cost = (hint.ConnectivityCost == NetworkConnectivityCostHintFixed ? fixed : hint.ConnectivityCost == NetworkConnectivityCostHintVariable ? variable : 0)
        | (hint.OverDataLimit ? over_limit : 0) | (hint.Roaming ? roaming : 0);
    switch (hint.ConnectivityLevel) {
    case NetworkConnectivityLevelHintNone: *connectivity = 0; return true;
    case NetworkConnectivityLevelHintLocalAccess: *connectivity = local; return true;
    case NetworkConnectivityLevelHintInternetAccess:
    case NetworkConnectivityLevelHintConstrainedInternetAccess: *connectivity = internet; return true;
    default: return false;
    }
}

static VOID WINAPI network_changed(PVOID context, NL_NETWORK_CONNECTIVITY_HINT hint) {
    (void)hint;
    ((void (*)(void))context)();
}

static VOID WINAPI address_changed(PVOID context, PMIB_UNICASTIPADDRESS_ROW address, MIB_NOTIFICATION_TYPE type) {
    (void)address, (void)type;
    ((void (*)(void))context)();
}

static BOOL CALLBACK watch_network(PINIT_ONCE once, PVOID changed, PVOID *context) {
    (void)once, (void)context;
    HANDLE watch = NULL;
    if (network_watcher != NULL) {
        network_watcher(network_changed, changed, FALSE, &watch);
    }
    if (address_watcher != NULL) {
        address_watcher(AF_UNSPEC, address_changed, changed, FALSE, &watch);
    }
    return TRUE;
}

void client_network_watch_once(void (*changed)(void)) {
    static INIT_ONCE once = INIT_ONCE_STATIC_INIT;
    prepare_network();
    InitOnceExecuteOnce(&once, watch_network, (PVOID)changed, NULL);
}

bool client_is_packaged(void) {
    UINT32 length = 0;
    return GetCurrentPackageFullName(&length, NULL) != APPMODEL_ERROR_NO_PACKAGE;
}

int32_t client_registry_read(const uint16_t *key, const uint16_t *name, uint16_t *value, int32_t capacity) {
    if (capacity <= 0 || value == NULL) {
        return -1;
    }
    DWORD size = (DWORD)capacity * sizeof(*value);
    LSTATUS status = RegGetValueW(HKEY_CURRENT_USER, key, name, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND, NULL, value, &size);
    return status == ERROR_SUCCESS ? (int32_t)wcsnlen((const wchar_t *)value, (size_t)capacity) : status == ERROR_MORE_DATA ? 0 : -1;
}

bool client_registry_write(const uint16_t *key, const uint16_t *name, const uint16_t *value) {
    return RegSetKeyValueW(HKEY_CURRENT_USER, key, name, REG_SZ, value, (DWORD)((wcslen(value) + 1) * sizeof(*value))) == ERROR_SUCCESS;
}

void client_associations_changed(void) {
    SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, NULL, NULL);
}

#endif
