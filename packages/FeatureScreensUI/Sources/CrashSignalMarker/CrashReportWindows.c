#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include "CrashSignalMarker.h"
#include "CrashReportWindows.h"
#include "CrashFileWindows.h"
#include "CrashMarkerText.h"
#include <string.h>

#pragma comment(lib, "ntdll")

NTSYSAPI NTSTATUS NTAPI NtGetNextThread(HANDLE process, HANDLE thread, ACCESS_MASK access, ULONG attributes, ULONG flags, HANDLE *next);

enum {
    imageCapacity = 512,
    threadCapacity = 512,
    crashedThreadFrames = 256,
    otherThreadFrames = 64,
    threadTextLimit = 24 << 10,
    reportCapacity = 1 << 20,
    otherThreadsMilliseconds = 1500,
    reportMilliseconds = 3000,
    stuckMilliseconds = 100,
    threadNameInformation = 38,
};

typedef struct {
    DWORD64 base;
    DWORD size, timestamp, age;
    GUID identifier;
    wchar_t name[64];
} CrashImage;

#if defined(_M_ARM64)
#define contextProgramCounter Pc
#define contextStackPointer Sp
#define crashArchitecture "arm64"
#else
#define contextProgramCounter Rip
#define contextStackPointer Rsp
#define crashArchitecture "x86_64"
#endif

static CrashFile reportFile;
static char reportBeginning[8 << 10];
static char reportText[reportCapacity];
static size_t reportLength;
static CrashImage images[imageCapacity];
static size_t imageCount;
static CONTEXT threadContext;
static __declspec(align(8)) unsigned char threadName[sizeof(UNICODE_STRING) + 1024];
static HANDLE reportRequested, reportFinished;
static DWORD reportThread;
static void *volatile suspendedThread;
static volatile LONG readThreads, isReportLate;

static struct {
    DWORD thread, code;
    DWORD64 information[2];
    DWORD informationCount;
    CONTEXT context;
    char signalName[16], queue[512];
} request;

static void addText(const char *text) {
    size_t length = strlen(text);
    if (length <= sizeof(reportText) - reportLength) {
        memcpy(reportText + reportLength, text, length);
        reportLength += length;
    }
}

static void addNumber(const char *key, long long value) {
    char digits[32];
    digits[appendCrashNumber(digits, 0, value)] = 0;
    addText(key);
    addText(digits);
}

static void addHexadecimal(DWORD64 value, int digits) {
    char text[17];
    for (int i = 0; i < digits; i++) {
        text[i] = "0123456789abcdef"[value >> 4 * (digits - 1 - i) & 15];
    }
    text[digits] = 0;
    addText(text);
}

static void addCharacter(wchar_t character) {
    char text[2] = { (char)character, 0 };
    if (character < 0x20 || (character >= 0xd800 && character < 0xe000)) {
        addText("?");
    } else if (character > 0x7e || character == '"' || character == '\\') {
        addText("\\u");
        addHexadecimal(character, 4);
    } else {
        addText(text);
    }
}

static void addPadded(int value, int digits, const char *after) {
    char text[5];
    for (int i = digits - 1; i >= 0; i--) {
        text[i] = (char)('0' + value % 10);
        value /= 10;
    }
    text[digits] = 0;
    addText(text);
    addText(after);
}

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
    image->timestamp = headers.FileHeader.TimeDateStamp;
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
            image->identifier = symbols.identifier;
            image->age = symbols.age;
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

static void addImages(void) {
    addText(",\"usedImages\":[");
    for (size_t i = 0; i < imageCount; i++) {
        const CrashImage *image = &images[i];
        const GUID *identifier = &image->identifier;
        addNumber("{\"source\":\"P\",\"arch\":\"" crashArchitecture "\",\"base\":", (long long)image->base);
        addNumber(",\"size\":", image->size);
        addNumber(",\"timestamp\":", image->timestamp);
        addNumber(",\"age\":", image->age);
        addText(",\"uuid\":\"");
        addHexadecimal(identifier->Data1, 8);
        addText("-");
        addHexadecimal(identifier->Data2, 4);
        addText("-");
        addHexadecimal(identifier->Data3, 4);
        for (int byte = 0; byte < 8; byte++) {
            addText(byte == 0 || byte == 2 ? "-" : "");
            addHexadecimal(identifier->Data4[byte], 2);
        }
        addText("\",\"name\":\"");
        for (size_t character = 0; image->name[character] != 0; character++) {
            addCharacter(image->name[character]);
        }
        addText("\"},");
    }
    addText("{\"source\":\"A\",\"base\":0,\"size\":0,\"uuid\":\"00000000-0000-0000-0000-000000000000\"}]");
}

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

static void addFrame(DWORD64 address) {
    size_t index = 0;
    while (index < imageCount && address - images[index].base >= images[index].size) {
        index++;
    }
    addNumber("{\"imageIndex\":", (long long)index);
    addNumber(",\"imageOffset\":", (long long)(address - (index < imageCount ? images[index].base : 0)));
    addText("}");
}

static void addThread(DWORD identifier, HANDLE thread, CONTEXT *context, int frames) {
    const UNICODE_STRING *name = (const UNICODE_STRING *)threadName;
    addNumber("{\"id\":", identifier);
    if (NtQueryInformationThread(thread, (THREADINFOCLASS)threadNameInformation, threadName, sizeof(threadName), NULL) >= 0 && name->Length > 0) {
        addText(",\"name\":\"");
        for (size_t i = 0; i < name->Length / sizeof(wchar_t) && i < 64; i++) {
            addCharacter(name->Buffer[i]);
        }
        addText("\"");
    }
    if (identifier == request.thread) {
        addText(",\"triggered\":true,\"queue\":\"");
        for (size_t i = 0; request.queue[i] != 0; i++) {
            addCharacter((unsigned char)request.queue[i]);
        }
        addText("\"");
    }
    addText(",\"frames\":[");
    for (int i = 0; i < frames; i++) {
        addText(i > 0 ? "," : "");
        addFrame(context->contextProgramCounter);
        if (i + 1 == frames || !unwindFrame(context, i == 0)) {
            break;
        }
    }
    addText("]}");
}

static void addException(void) {
    SYSTEMTIME now;
    GetSystemTime(&now);
    addText(",\"captureTime\":\"");
    addPadded(now.wYear, 4, "-");
    addPadded(now.wMonth, 2, "-");
    addPadded(now.wDay, 2, " ");
    addPadded(now.wHour, 2, ":");
    addPadded(now.wMinute, 2, ":");
    addPadded(now.wSecond, 2, ".");
    addPadded(now.wMilliseconds, 3, " +0000\",\"exception\":{\"signal\":\"");
    addText(request.signalName);
    addText("\",\"type\":\"0x");
    addHexadecimal(request.code, 8);
    addText("\",\"codes\":\"");
    for (DWORD i = 0; i < request.informationCount; i++) {
        addText(i > 0 ? ", 0x" : "0x");
        addHexadecimal(request.information[i], 16);
    }
    addText("\"}");
}

static int saveReport(HANDLE file) {
    DWORD written = 0;
    size_t length = reportLength;
    addText("]}");
    SetFilePointer(file, 0, NULL, FILE_BEGIN);
    int isWhole = WriteFile(file, reportText, (DWORD)reportLength, &written, NULL) && written == reportLength;
    SetEndOfFile(file);
    reportLength = length;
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

static void writeReport(HANDLE file) {
    HANDLE thread = OpenThread(THREAD_QUERY_INFORMATION, FALSE, request.thread);
    collectImages();
    addText(reportBeginning);
    addException();
    addImages();
    addText(",\"faultingThread\":0,\"threads\":[");
    size_t start = reportLength;
    addThread(request.thread, thread, &request.context, 1);
    saveReport(file);
    reportLength = start;
    addThread(request.thread, thread, &request.context, crashedThreadFrames);
    size_t length = reportLength;
    if (saveReport(file)) {
        addOtherThreads();
        if (!saveReport(file)) {
            reportLength = length;
            saveReport(file);
        }
    }
}

static DWORD WINAPI reportMain(void *argument) {
    WaitForSingleObject(reportRequested, INFINITE);
    HANDLE file = openCrashFile(&reportFile);
    if (file != NULL) {
        __try {
            writeReport(file);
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
