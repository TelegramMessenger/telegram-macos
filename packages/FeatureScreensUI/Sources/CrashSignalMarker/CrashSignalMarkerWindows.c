#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include "CrashSignalMarker.h"
#include "CrashMarkerText.h"
#include <windows.h>
#include <winternl.h>
#include <signal.h>
#include <string.h>
#include <wchar.h>

#pragma comment(lib, "ntdll")
#pragma comment(lib, "dispatch")

__declspec(dllimport) const char *dispatch_queue_get_label(void *queue);

enum { breakpointSignal = 5, threadNameInformation = 38, pathCapacity = 2048 };

typedef void (__cdecl *AbortHandler)(int);

static wchar_t crashMarkerPath[pathCapacity];
static UNICODE_STRING crashMarkerName;
static char crashMarkerBundleVersion[64];
static LPTOP_LEVEL_EXCEPTION_FILTER previousCrashFilter;
static AbortHandler previousAbortHandler;
static volatile ULONGLONG crashClockStart;
static volatile LONG crashMarkerArmed;
static volatile LONG crashMarkerWritten;
static volatile LONG crashMarkerDone;
static volatile DWORD crashMarkerWriter;
static int crashFilterInstalled;
static char crashText[512];
static __declspec(align(8)) unsigned char crashThreadName[sizeof(UNICODE_STRING) + 1024];

static int crashSignal(DWORD code) {
    switch (code) {
    case EXCEPTION_ILLEGAL_INSTRUCTION:
    case EXCEPTION_PRIV_INSTRUCTION:
        return SIGILL;
    case EXCEPTION_BREAKPOINT:
    case EXCEPTION_SINGLE_STEP:
        return breakpointSignal;
    case EXCEPTION_INT_DIVIDE_BY_ZERO:
    case EXCEPTION_INT_OVERFLOW:
    case EXCEPTION_FLT_DENORMAL_OPERAND:
    case EXCEPTION_FLT_DIVIDE_BY_ZERO:
    case EXCEPTION_FLT_INEXACT_RESULT:
    case EXCEPTION_FLT_INVALID_OPERATION:
    case EXCEPTION_FLT_OVERFLOW:
    case EXCEPTION_FLT_STACK_CHECK:
    case EXCEPTION_FLT_UNDERFLOW:
        return SIGFPE;
    case EXCEPTION_ACCESS_VIOLATION:
    case EXCEPTION_ARRAY_BOUNDS_EXCEEDED:
    case EXCEPTION_DATATYPE_MISALIGNMENT:
    case EXCEPTION_GUARD_PAGE:
    case EXCEPTION_IN_PAGE_ERROR:
    case EXCEPTION_STACK_OVERFLOW:
        return SIGSEGV;
    default:
        return SIGABRT;
    }
}

static int prepareCrashMarkerPath(const char *path) {
    static wchar_t wide[pathCapacity], full[pathCapacity];
    DWORD length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, pathCapacity) == 0 ? 0 : GetFullPathNameW(wide, pathCapacity, full, NULL);
    if (length == 0 || length >= pathCapacity) {
        return 0;
    }
    int local = wcsncmp(full, L"\\\\", 2) != 0, verbatim = wcsncmp(full, L"\\\\?\\", 4) == 0;
    const wchar_t *prefix = local || verbatim ? L"\\??\\" : L"\\??\\UNC\\";
    const wchar_t *rest = full + (local ? 0 : verbatim ? 4 : 2);
    if (wcslen(prefix) + wcslen(rest) >= pathCapacity) {
        return 0;
    }
    wcscpy_s(crashMarkerPath, pathCapacity, prefix);
    wcscat_s(crashMarkerPath, pathCapacity, rest);
    RtlInitUnicodeString(&crashMarkerName, crashMarkerPath);
    return 1;
}

static HANDLE openCrashMarker(void) {
    HANDLE file = NULL;
    IO_STATUS_BLOCK status;
    OBJECT_ATTRIBUTES attributes;
    InitializeObjectAttributes(&attributes, &crashMarkerName, OBJ_CASE_INSENSITIVE, NULL, NULL);
    NTSTATUS result = NtCreateFile(&file, FILE_GENERIC_WRITE, &attributes, &status, NULL, FILE_ATTRIBUTE_NORMAL, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, FILE_OVERWRITE_IF, FILE_SYNCHRONOUS_IO_NONALERT | FILE_NON_DIRECTORY_FILE, NULL, 0);
    return result >= 0 ? file : NULL;
}

static void writeCrashText(HANDLE file, size_t length) {
    DWORD written;
    WriteFile(file, crashText, (DWORD)length, &written, NULL);
}

static size_t crashQueueLine(void) {
    __try {
        const char *label = dispatch_queue_get_label(NULL);
        return appendCrashLine(crashText, 0, sizeof(crashText), "queue ", label != NULL ? label : "");
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return appendCrashLine(crashText, 0, sizeof(crashText), "queue ", "");
    }
}

static size_t crashThreadLine(void) {
    char name[64];
    size_t length = 0;
    const UNICODE_STRING *text = (const UNICODE_STRING *)crashThreadName;
    if (NtQueryInformationThread(GetCurrentThread(), (THREADINFOCLASS)threadNameInformation, crashThreadName, sizeof(crashThreadName), NULL) >= 0) {
        while (length < text->Length / sizeof(wchar_t) && length < sizeof(name) - 1) {
            wchar_t character = text->Buffer[length];
            name[length++] = character > 0x7e ? '?' : (char)character;
        }
    }
    name[length] = 0;
    return appendCrashLine(crashText, 0, sizeof(crashText), "thread ", name);
}

static void writeCrashMarker(int signalNumber) {
    if (!crashMarkerArmed) {
        return;
    }
    DWORD thread = GetCurrentThreadId();
    if (InterlockedExchange(&crashMarkerWritten, 1) != 0) {
        for (int waits = 0; crashMarkerWriter != thread && !crashMarkerDone && waits < 200; waits++) {
            Sleep(10);
        }
        return;
    }
    crashMarkerWriter = thread;
    HANDLE file = openCrashMarker();
    if (file != NULL) {
        size_t length = appendCrashNumber(crashText, 0, signalNumber);
        crashText[length++] = ' ';
        length = appendCrashNumber(crashText, length, (long long)(GetTickCount64() / 1000 - crashClockStart));
        crashText[length++] = '\n';
        length = appendCrashLine(crashText, length, sizeof(crashText), "bundle ", crashMarkerBundleVersion);
        writeCrashText(file, length);
        writeCrashText(file, crashQueueLine());
        writeCrashText(file, crashThreadLine());
        CloseHandle(file);
    }
    crashMarkerDone = 1;
}

static LONG WINAPI handleCrashException(EXCEPTION_POINTERS *exception) {
    writeCrashMarker(crashSignal(exception->ExceptionRecord->ExceptionCode));
    return previousCrashFilter != NULL ? previousCrashFilter(exception) : EXCEPTION_CONTINUE_SEARCH;
}

static void __cdecl handleAbort(int signalNumber) {
    if (crashMarkerArmed) {
        signal(SIGABRT, handleAbort);
        writeCrashMarker(signalNumber);
        signal(SIGABRT, SIG_DFL);
    }
    if (previousAbortHandler != SIG_DFL && previousAbortHandler != SIG_IGN && previousAbortHandler != SIG_ERR) {
        previousAbortHandler(signalNumber);
    }
}

void armCrashSignalMarker(const char * _Nonnull markerPath, const char * _Nonnull bundleVersion) {
    crashClockStart = GetTickCount64() / 1000;
    crashMarkerWritten = 0;
    crashMarkerDone = 0;
    crashMarkerWriter = 0;
    crashMarkerArmed = 1;
    if (crashFilterInstalled || !prepareCrashMarkerPath(markerPath)) {
        return;
    }
    strncpy_s(crashMarkerBundleVersion, sizeof(crashMarkerBundleVersion), bundleVersion, _TRUNCATE);
    crashFilterInstalled = 1;
    previousCrashFilter = SetUnhandledExceptionFilter(handleCrashException);
    previousAbortHandler = signal(SIGABRT, handleAbort);
}

void disarmCrashSignalMarker(void) {
    crashMarkerArmed = 0;
}
#endif
