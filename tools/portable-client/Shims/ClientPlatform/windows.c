#if defined(_WIN32)

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <dpapi.h>
#include <fcntl.h>
#include <io.h>
#include <stdlib.h>
#include <string.h>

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

#endif
