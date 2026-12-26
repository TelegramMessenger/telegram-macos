#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include "CrashSignalMarker.h"
#include "CrashReportWindows.h"
#include "CrashFileWindows.h"

typedef wchar_t CrashCharacter;
typedef CONTEXT CrashContext;
typedef HANDLE CrashThread, CrashReportFile;
typedef struct { DWORD timestamp, age; } CrashImageDetails;

#include "CrashReportText.h"

#pragma comment(lib, "ntdll")

NTSYSAPI NTSTATUS NTAPI NtGetNextThread(HANDLE process, HANDLE thread, ACCESS_MASK access, ULONG attributes, ULONG flags, HANDLE *next);

enum { stuckMilliseconds = 100, threadNameInformation = 38 };

#if defined(_M_ARM64)
#define contextProgramCounter Pc
#define contextStackPointer Sp
#else
#define contextProgramCounter Rip
#define contextStackPointer Rsp
#endif

static CrashFile reportFile;
static CONTEXT threadContext;
static __declspec(align(8)) unsigned char threadName[sizeof(UNICODE_STRING) + 1024];
static HANDLE reportRequested, reportFinished;
static DWORD reportThread;
static void *volatile suspendedThread;
static volatile LONG readThreads, isReportLate;

static int readMemory(void *result, const void *address, size_t size) {
    SIZE_T count = 0;
    return ReadProcessMemory(GetCurrentProcess(), address, result, size, &count) && count == size;
}

static void readImageHeaders(CrashImage *image) {
    const unsigned char *base = (const unsigned char *)image->base;
    IMAGE_DOS_HEADER start;
    IMAGE_NT_HEADERS headers;
    if (!readMemory(&start, base, sizeof(start)) || !readMemory(&headers, base + start.e_lfanew, sizeof(headers))) {
        return;
    }
    image->size = headers.OptionalHeader.SizeOfImage;
    image->details.timestamp = headers.FileHeader.TimeDateStamp;
    IMAGE_DATA_DIRECTORY directory = headers.OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_DEBUG];
    for (DWORD i = 0; directory.VirtualAddress != 0 && i < directory.Size / sizeof(IMAGE_DEBUG_DIRECTORY) && i < 16; i++) {
        IMAGE_DEBUG_DIRECTORY entry;
        struct {
            char mark[4];
            GUID identifier;
            DWORD age;
        } symbols;
        if (readMemory(&entry, base + directory.VirtualAddress + i * sizeof(entry), sizeof(entry)) && entry.Type == IMAGE_DEBUG_TYPE_CODEVIEW && entry.AddressOfRawData != 0
            && readMemory(&symbols, base + entry.AddressOfRawData, sizeof(symbols)) && memcmp(symbols.mark, "RSDS", 4) == 0) {
            static const unsigned char order[] = { 3, 2, 1, 0, 5, 4, 7, 6, 8, 9, 10, 11, 12, 13, 14, 15 };
            for (int byte = 0; byte < 16; byte++) {
                image->identifier[byte] = ((const unsigned char *)&symbols.identifier)[order[byte]];
            }
            image->details.age = symbols.age;
            return;
        }
    }
}

static void collectImages(void) {
    static wchar_t path[260];
    const LIST_ENTRY *first = &NtCurrentTeb()->ProcessEnvironmentBlock->Ldr->InMemoryOrderModuleList, *link = first->Flink;
    LDR_DATA_TABLE_ENTRY entry;
    while (link != first && imageCount < imageCapacity && readMemory(&entry, CONTAINING_RECORD(link, LDR_DATA_TABLE_ENTRY, InMemoryOrderLinks), sizeof(entry))) {
        CrashImage *image = &images[imageCount++];
        size_t length = entry.FullDllName.Length / sizeof(wchar_t), end = length < 260 ? length : 260, start = end;
        if (readMemory(path, entry.FullDllName.Buffer + length - end, end * sizeof(wchar_t))) {
            while (start > 0 && path[start - 1] != '\\') {
                start--;
            }
            for (size_t i = start; i < end && i - start < sizeof(image->name) / sizeof(wchar_t) - 1; i++) {
                image->name[i - start] = path[i];
            }
        }
        image->base = (DWORD64)entry.DllBase;
        readImageHeaders(image);
        link = entry.InMemoryOrderLinks.Flink;
    }
}

static int holdsCode(const CrashImage *image, unsigned long long address) { return address - image->base < image->size; }

static void addImageDetails(const CrashImage *image) {
    addNumber(",\"timestamp\":", image->details.timestamp);
    addNumber(",\"age\":", image->details.age);
}

static unsigned long long programCounter(const CONTEXT *context) { return context->contextProgramCounter; }

static int unwindFrame(CONTEXT *context, int isFirst) {
    DWORD64 base = 0, frame = 0, stack = context->contextStackPointer, address = context->contextProgramCounter;
#if defined(_M_ARM64)
    address -= isFirst ? 0 : 4;
#endif
    __try {
        void *data = NULL;
        PRUNTIME_FUNCTION function = RtlLookupFunctionEntry(address, &base, NULL);
        if (function != NULL) {
            RtlVirtualUnwind(UNW_FLAG_NHANDLER, base, address, function, context, &data, &frame, NULL);
        } else if (!isFirst) {
            return 0;
        } else {
#if defined(_M_ARM64)
            context->Pc = context->Lr;
#else
            if (!readMemory(&context->Rip, (const void *)context->Rsp, sizeof(context->Rip))) {
                return 0;
            }
            context->Rsp += sizeof(context->Rip);
#endif
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return 0;
    }
    return context->contextProgramCounter != 0 && context->contextStackPointer >= stack;
}

static size_t readThreadName(HANDLE thread, const wchar_t **name) {
    const UNICODE_STRING *text = (const UNICODE_STRING *)threadName;
    if (NtQueryInformationThread(thread, (THREADINFOCLASS)threadNameInformation, threadName, sizeof(threadName), NULL) < 0) {
        return 0;
    }
    *name = text->Buffer;
    return text->Length / sizeof(wchar_t);
}

static void addCurrentTime(void) {
    SYSTEMTIME now;
    GetSystemTime(&now);
    addTime(now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond, now.wMilliseconds);
}

static int writeReportText(HANDLE file) {
    DWORD written = 0;
    SetFilePointer(file, 0, NULL, FILE_BEGIN);
    int isWhole = WriteFile(file, reportText, (DWORD)reportLength, &written, NULL) && written == reportLength;
    SetEndOfFile(file);
    return isWhole;
}

static void resumeSuspendedThread(void) {
    HANDLE thread = InterlockedExchangePointer(&suspendedThread, NULL);
    if (thread != NULL) {
        ResumeThread(thread);
    }
}

static void addOtherThreads(void) {
    HANDLE thread = NULL, next = NULL;
    ULONGLONG end = GetTickCount64() + otherThreadsMilliseconds;
    for (int i = 0; i < threadCapacity && NtGetNextThread(GetCurrentProcess(), thread, THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, 0, 0, &next) >= 0; i++) {
        if (thread != NULL) {
            CloseHandle(thread);
        }
        thread = next;
        DWORD identifier = GetThreadId(thread);
        if (isReportLate || GetTickCount64() > end || sizeof(reportText) - reportLength < threadTextLimit) {
            break;
        }
        if (identifier == request.thread || identifier == reportThread || SuspendThread(thread) == (DWORD)-1) {
            continue;
        }
        InterlockedExchangePointer(&suspendedThread, thread);
        threadContext.ContextFlags = CONTEXT_FULL;
        if (!isReportLate && GetThreadContext(thread, &threadContext)) {
            addText(",");
            addThread(identifier, thread, &threadContext, otherThreadFrames);
        }
        InterlockedIncrement(&readThreads);
        resumeSuspendedThread();
    }
    if (thread != NULL) {
        CloseHandle(thread);
    }
}

static DWORD WINAPI reportMain(void *argument) {
    WaitForSingleObject(reportRequested, INFINITE);
    HANDLE file = openCrashFile(&reportFile);
    if (file != NULL) {
        __try {
            writeReport(file, OpenThread(THREAD_QUERY_INFORMATION, FALSE, request.thread));
        } __except (EXCEPTION_EXECUTE_HANDLER) {
            resumeSuspendedThread();
        }
        CloseHandle(file);
    }
    SetEvent(reportFinished);
    return 0;
}

void writeCrashReport(const EXCEPTION_RECORD *exception, const CONTEXT *context, const char *signalName, const char *queue) {
    if (reportThread == 0 || reportThread == GetCurrentThreadId()) {
        return;
    }
    request.thread = GetCurrentThreadId();
    request.context = *context;
    request.context.ContextFlags = CONTEXT_FULL;
    request.code = 0;
    request.informationCount = 0;
    if (exception != NULL) {
        request.code = exception->ExceptionCode;
        int hasAddress = exception->ExceptionCode == EXCEPTION_ACCESS_VIOLATION || exception->ExceptionCode == EXCEPTION_IN_PAGE_ERROR;
        for (DWORD i = 0; hasAddress && i < 2 && i < exception->NumberParameters; i++) {
            request.information[request.informationCount++] = exception->ExceptionInformation[i];
        }
    }
    strncpy_s(request.signalName, sizeof(request.signalName), signalName, _TRUNCATE);
    strncpy_s(request.queue, sizeof(request.queue), queue, _TRUNCATE);
    SetEvent(reportRequested);
    LONG threads = 0;
    for (int waited = 0; waited < reportMilliseconds; waited += stuckMilliseconds) {
        if (WaitForSingleObject(reportFinished, stuckMilliseconds) == WAIT_OBJECT_0) {
            return;
        }
        if (readThreads == threads) {
            resumeSuspendedThread();
        }
        threads = readThreads;
    }
    InterlockedExchange(&isReportLate, 1);
    resumeSuspendedThread();
}

int armCrashReport(const char * _Nonnull path, const char * _Nonnull beginning) {
    if (reportThread != 0) {
        return 1;
    }
    if (strlen(beginning) >= sizeof(reportBeginning) || !prepareCrashFile(&reportFile, path)) {
        return 0;
    }
    memcpy(reportBeginning, beginning, strlen(beginning) + 1);
    reportRequested = CreateEventW(NULL, TRUE, FALSE, NULL);
    reportFinished = CreateEventW(NULL, TRUE, FALSE, NULL);
    HANDLE thread = reportRequested == NULL || reportFinished == NULL ? NULL : CreateThread(NULL, 64 << 10, reportMain, NULL, STACK_SIZE_PARAM_IS_A_RESERVATION, &reportThread);
    if (thread == NULL) {
        reportThread = 0;
        return 0;
    }
    SetThreadDescription(thread, L"crash-report");
    CloseHandle(thread);
    return 1;
}
#endif
