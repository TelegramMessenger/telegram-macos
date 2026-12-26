#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include "CrashSignalMarker.h"
#include "CrashMarkerText.h"
#include "CrashFileWindows.h"
#include "CrashReportWindows.h"
#include <signal.h>
#include <stdlib.h>
#include <string.h>

#pragma comment(lib, "ntdll")
#pragma comment(lib, "dispatch")

__declspec(dllimport) const char *dispatch_queue_get_label(void *queue);

enum { breakpointSignal = 5, threadNameInformation = 38, setThreadNameException = 0x406d1388 };

static const DWORD heapCorruption = 0xc0000374, fastFail = 0xc0000409;

typedef void (__cdecl *AbortHandler)(int);

static CrashFile crashMarkerFile;
static char crashMarkerBundleVersion[64];
static LPTOP_LEVEL_EXCEPTION_FILTER previousCrashFilter;
static AbortHandler previousAbortHandler;
static _invalid_parameter_handler previousInvalidParameterHandler;
static volatile ULONGLONG crashClockStart;
static volatile LONG crashMarkerArmed;
static volatile LONG crashMarkerWritten;
static volatile LONG crashMarkerDone;
static volatile DWORD crashMarkerWriter;
static int crashFilterInstalled;
static char crashText[512];
static char crashQueue[sizeof(crashText)];
static CONTEXT crashContext;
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

static const char *crashSignalName(int signalNumber) {
    switch (signalNumber) {
    case SIGILL:
        return "SIGILL";
    case breakpointSignal:
        return "SIGTRAP";
    case SIGFPE:
        return "SIGFPE";
    case SIGSEGV:
        return "SIGSEGV";
    default:
        return "SIGABRT";
    }
}

static void writeCrashText(HANDLE file, size_t length) {
    DWORD written;
    WriteFile(file, crashText, (DWORD)length, &written, NULL);
}

static void readCrashQueue(void) {
    __try {
        const char *label = dispatch_queue_get_label(NULL);
        crashQueue[appendCrashText(crashQueue, 0, sizeof(crashQueue) - 1, label != NULL ? label : "")] = 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        crashQueue[0] = 0;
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

static void writeCrashMarker(int signalNumber, const EXCEPTION_POINTERS *exception) {
    if (!crashMarkerArmed) {
        return;
    }
    DWORD thread = GetCurrentThreadId();
    if (InterlockedExchange(&crashMarkerWritten, 1) != 0) {
        for (int waits = 0; crashMarkerWriter != thread && !crashMarkerDone && waits < 400; waits++) {
            Sleep(10);
        }
        return;
    }
    crashMarkerWriter = thread;
    HANDLE file = openCrashFile(&crashMarkerFile);
    if (file != NULL) {
        size_t length = appendCrashNumber(crashText, 0, signalNumber);
        crashText[length++] = ' ';
        length = appendCrashNumber(crashText, length, (long long)(GetTickCount64() / 1000 - crashClockStart));
        crashText[length++] = '\n';
        length = appendCrashLine(crashText, length, sizeof(crashText), "bundle ", crashMarkerBundleVersion);
        writeCrashText(file, length);
    }
    readCrashQueue();
    if (file != NULL) {
        writeCrashText(file, appendCrashLine(crashText, 0, sizeof(crashText), "queue ", crashQueue));
        writeCrashText(file, crashThreadLine());
        CloseHandle(file);
    }
    if (exception == NULL) {
        RtlCaptureContext(&crashContext);
    }
    writeCrashReport(exception != NULL ? exception->ExceptionRecord : NULL, exception != NULL ? exception->ContextRecord : &crashContext, crashSignalName(signalNumber), crashQueue);
    crashMarkerDone = 1;
}

static LONG WINAPI handleCrashException(EXCEPTION_POINTERS *exception) {
    writeCrashMarker(crashSignal(exception->ExceptionRecord->ExceptionCode), exception);
    return previousCrashFilter != NULL ? previousCrashFilter(exception) : EXCEPTION_CONTINUE_SEARCH;
}

static LONG CALLBACK handleHeapCorruption(EXCEPTION_POINTERS *exception) {
    if (exception->ExceptionRecord->ExceptionCode == heapCorruption) {
        writeCrashMarker(SIGABRT, exception);
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

static void __cdecl handleInvalidParameter(const wchar_t *expression, const wchar_t *function, const wchar_t *file, unsigned int line, uintptr_t reserved) {
    if (previousInvalidParameterHandler != NULL) {
        previousInvalidParameterHandler(expression, function, file, line, reserved);
        return;
    }
    EXCEPTION_RECORD record = { .ExceptionCode = fastFail };
    CONTEXT context;
    RtlCaptureContext(&context);
    writeCrashMarker(SIGABRT, &(EXCEPTION_POINTERS){ &record, &context });
    __fastfail(FAST_FAIL_INVALID_ARG);
}

static void __cdecl handleAbort(int signalNumber) {
    if (crashMarkerArmed) {
        signal(SIGABRT, handleAbort);
        writeCrashMarker(signalNumber, NULL);
        signal(SIGABRT, SIG_DFL);
    }
    if (previousAbortHandler != SIG_DFL && previousAbortHandler != SIG_IGN && previousAbortHandler != SIG_ERR) {
        previousAbortHandler(signalNumber);
    }
}

static void letSwiftInstallItsCrashFilter(void) {
    __try {
        RaiseException(setThreadNameException, 0, 0, NULL);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
    }
}

void armCrashSignalMarker(const char * _Nonnull markerPath, const char * _Nonnull bundleVersion) {
    crashClockStart = GetTickCount64() / 1000;
    crashMarkerWritten = 0;
    crashMarkerDone = 0;
    crashMarkerWriter = 0;
    crashMarkerArmed = 1;
    if (crashFilterInstalled || !prepareCrashFile(&crashMarkerFile, markerPath)) {
        return;
    }
    strncpy_s(crashMarkerBundleVersion, sizeof(crashMarkerBundleVersion), bundleVersion, _TRUNCATE);
    crashFilterInstalled = 1;
    letSwiftInstallItsCrashFilter();
    previousCrashFilter = SetUnhandledExceptionFilter(handleCrashException);
    previousAbortHandler = signal(SIGABRT, handleAbort);
    previousInvalidParameterHandler = _set_invalid_parameter_handler(handleInvalidParameter);
    AddVectoredExceptionHandler(0, handleHeapCorruption);
}

void disarmCrashSignalMarker(void) {
    crashMarkerArmed = 0;
}
#endif
