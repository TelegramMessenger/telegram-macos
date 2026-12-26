#if defined(__linux__)
#define _GNU_SOURCE
#endif
#include "CrashSignalMarkerCrashes.h"
#include "CrashSignalMarker.h"
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const char *kind;
    const char *thread;
    const char *queue;
} Crash;

#if defined(_WIN32)
#include <windows.h>
#include <intrin.h>
#pragma comment(lib, "dispatch")
#define IMPORTED __declspec(dllimport)

static void say(const char *text) {
    DWORD written;
    WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), text, (DWORD)strlen(text), &written, NULL);
}

static LONG WINAPI previousFilter(EXCEPTION_POINTERS *exception) {
    say("previous");
    return EXCEPTION_CONTINUE_SEARCH;
}

static void previousAbort(int signalNumber) { say("previous"); }

static void previousInvalidParameter(const wchar_t *expression, const wchar_t *function, const wchar_t *file, unsigned int line, uintptr_t reserved) { say("previous"); }

static void installPrevious(void) {
    SetUnhandledExceptionFilter(previousFilter);
    signal(SIGABRT, previousAbort);
    _set_invalid_parameter_handler(previousInvalidParameter);
}

static void prepare(void) { SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX); }

static void removeSwiftCrashFilter(void) {
    __try {
        RaiseException(0x406d1388, 0, 0, NULL);
    } __except (EXCEPTION_EXECUTE_HANDLER) {
    }
    SetUnhandledExceptionFilter(NULL);
}

static void damageHeap(void) {
    void *block = HeapAlloc(GetProcessHeap(), 0, 64);
    for (int i = 0; i < 3; i++) { HeapFree(GetProcessHeap(), 0, block); }
}

static void callLibraryWrongly(void) { fclose(NULL); }

static DWORD WINAPI holdHeap(void *held) {
    HeapLock(GetProcessHeap());
    SetEvent(held);
    Sleep(INFINITE);
    return 0;
}

static void holdHeapOnAnotherThread(void) {
    HANDLE held = CreateEventW(NULL, TRUE, FALSE, NULL);
    CreateThread(NULL, 0, holdHeap, held, 0, NULL);
    WaitForSingleObject(held, INFINITE);
}

static DWORD WINAPI changeFunctionTables(void *started) {
    static RUNTIME_FUNCTION table[1];
    SetEvent(started);
    while (1) {
        RtlAddFunctionTable(table, 1, 0x10000);
        RtlDeleteFunctionTable(table);
    }
}

static DWORD WINAPI changeLibraries(void *started) {
    SetEvent(started);
    while (1) { FreeLibrary(LoadLibraryW(L"version.dll")); }
}

static void changeUnwindTablesOnOtherThreads(void) {
    HANDLE started = CreateEventW(NULL, FALSE, FALSE, NULL);
    LPTHREAD_START_ROUTINE work[] = { changeFunctionTables, changeLibraries, changeFunctionTables };
    for (int i = 0; i < 3; i++) {
        CreateThread(NULL, 0, work[i], started, 0, NULL);
        WaitForSingleObject(started, INFINITE);
    }
}

static int damageRegisters(EXCEPTION_POINTERS *exception) {
#if defined(_M_ARM64)
    exception->ContextRecord->Pc = exception->ContextRecord->Sp = exception->ContextRecord->Lr = 16;
#else
    exception->ContextRecord->Rip = exception->ContextRecord->Rsp = 16;
#endif
    return EXCEPTION_CONTINUE_SEARCH;
}

static void crashWithDamagedRegisters(void) {
    __try {
        RaiseException(EXCEPTION_ACCESS_VIOLATION, 0, 0, NULL);
    } __except (damageRegisters(GetExceptionInformation())) {
    }
}

static void nameThread(const char *name) {
    wchar_t wide[128];
    MultiByteToWideChar(CP_UTF8, 0, name, -1, wide, 128);
    SetThreadDescription(GetCurrentThread(), wide);
}
static void crashByOwnMeans(const char *kind) {}
#else
#include <pthread.h>
#include <unistd.h>
#define IMPORTED
#define __debugbreak __builtin_trap
#define __fastfail(code) _exit(70)

static void say(const char *text) { (void)!write(1, text, strlen(text)); }

static void previousHandler(int signalNumber) {
    say("previous");
    signal(signalNumber, SIG_DFL);
    raise(signalNumber);
}

static void returningHandler(int signalNumber) { say("returned"); }

static void installPrevious(void) {
    int signals[] = { SIGABRT, SIGBUS, SIGILL, SIGSEGV, SIGTRAP };
    for (size_t i = 0; i < sizeof(signals) / sizeof(signals[0]); i++) {
        signal(signals[i], previousHandler);
    }
}

static void prepare(void) { alarm(10); }

static void damageHeap(void) {}
static void callLibraryWrongly(void) {}
static void holdHeapOnAnotherThread(void) {}
static void changeUnwindTablesOnOtherThreads(void) {}
static void crashWithDamagedRegisters(void) {}

static void nameThread(const char *name) {
#if defined(__APPLE__)
    pthread_setname_np(name);
#else
    pthread_setname_np(pthread_self(), name);
#endif
}

#if defined(__linux__)
#include <dirent.h>
#include <errno.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <link.h>
#include <malloc.h>
#include <semaphore.h>
#include <stddef.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/syscall.h>

static sem_t started;
static const char *reportFile;

static int announceAndPause(struct dl_phdr_info *image, size_t size, void *argument) {
    sem_post(&started);
    while (1) { pause(); }
}

static void *holdLoaderLock(void *argument) { dl_iterate_phdr(announceAndPause, NULL); return NULL; }

static void *blockSignals(void *argument) {
    sigset_t every;
    sigfillset(&every);
    pthread_setname_np(pthread_self(), "blocked");
    pthread_sigmask(SIG_BLOCK, &every, NULL);
    return announceAndPause(NULL, 0, NULL) == 0 ? NULL : argument;
}

extern void *dispatch_get_global_queue(intptr_t priority, uintptr_t flags);
extern void dispatch_async_f(void *queue, void *context, void (*work)(void *));

static void pauseOnQueue(void *argument) { announceAndPause(NULL, 0, NULL); }

static void pauseInHandler(int signalNumber) { announceAndPause(NULL, 0, NULL); }

static void *interruptItself(void *argument) {
    static char memory[64 << 10];
    stack_t stack = { .ss_sp = memory, .ss_size = sizeof(memory) };
    struct sigaction action = { .sa_handler = pauseInHandler, .sa_flags = SA_ONSTACK };
    sigaltstack(&stack, NULL);
    sigaction(SIGUSR1, &action, NULL);
    pthread_kill(pthread_self(), SIGUSR1);
    return argument;
}

static void forbidReadingMemory(void) {
    struct sock_filter rules[] = {
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_process_vm_readv, 0, 1),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | EPERM),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
    };
    struct sock_fprog filter = { sizeof(rules) / sizeof(rules[0]), rules };
    prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0);
    syscall(SYS_seccomp, SECCOMP_SET_MODE_FILTER, SECCOMP_FILTER_FLAG_TSYNC, &filter);
}

static void crashOutsideOfImages(void) {
    volatile uint64_t words[4] = { 0, 0x5061747465726e21, 0, 0 };
    unsigned char *page = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
#if defined(__aarch64__)
    mprotect(page, 4096, PROT_READ | PROT_EXEC);
    __asm__ volatile("mov x29, %0\n br %1" : : "r"(words), "r"(page) : "memory");
#else
    memcpy(page, "\x0f\x0b", 2);
    mprotect(page, 4096, PROT_READ | PROT_EXEC);
    __asm__ volatile("mov %0, %%rbp\n jmp *%1" : : "r"(words), "r"(page) : "memory");
#endif
}

static pid_t findThread(const char *name) {
    DIR *threads = opendir("/proc/self/task");
    for (struct dirent *entry; (entry = readdir(threads)) != NULL;) {
        char path[300], found[32] = "";
        snprintf(path, sizeof(path), "/proc/self/task/%s/comm", entry->d_name);
        FILE *file = fopen(path, "r");
        if (file != NULL && fgets(found, sizeof(found), file) != NULL && strncmp(found, name, strlen(name)) == 0) { return atoi(entry->d_name); }
    }
    return 0;
}

static void *interruptReport(void *argument) {
    pid_t thread = findThread("crash-report");
    sem_post(&started);
    for (struct stat file = { 0 }; stat(reportFile, &file) != 0 || file.st_size == 0;) {}
    while (1) { syscall(SYS_tgkill, getpid(), thread, SIGSEGV); }
}

static void startThread(void *(*work)(void *)) {
    pthread_t thread;
    pthread_create(&thread, NULL, work, NULL);
    sem_wait(&started);
}

static void crashByOwnMeans(const char *kind) {
    if (strcmp(kind, "malloc") == 0) {
        char *volatile block = malloc(100000);
        *(volatile size_t *)(block + malloc_usable_size(block)) = SIZE_MAX;
        block = malloc(100000);
    }
    if (strcmp(kind, "sandbox") == 0) { forbidReadingMemory(); }
    if (strcmp(kind, "loader") == 0) { startThread(holdLoaderLock); }
    if (strcmp(kind, "blocked") == 0) { startThread(blockSignals); }
    if (strcmp(kind, "outside") == 0) { crashOutsideOfImages(); }
    if (strcmp(kind, "sent") == 0) {
        raise(SIGSEGV);
        _exit(7);
    }
    if (strcmp(kind, "worker") == 0) {
        dispatch_async_f(dispatch_get_global_queue(0, 0), NULL, pauseOnQueue);
        sem_wait(&started);
    }
    if (strcmp(kind, "handler") == 0) { startThread(interruptItself); }
    if (strcmp(kind, "interrupted") == 0) { startThread(interruptReport); }
    if (strcmp(kind, "jump") == 0) { ((void (*)(void))16)(); }
    if (strcmp(kind, "leaf") == 0) { memset((void *)16, (int)strlen(kind), 1 << 20); }
}
#else
static void crashByOwnMeans(const char *kind) {}
#endif
#endif

IMPORTED extern void *dispatch_queue_create(const char *label, void *attributes);
IMPORTED extern void dispatch_sync_f(void *queue, void *context, void (*work)(void *));

static void *crashQueue;

static int overflow(int depth) {
    volatile char frame[512];
    frame[depth % 512] = 1;
    return overflow(depth + 1) + frame[0];
}

static void crash(void *argument) {
    const char *kind = ((const Crash *)argument)->kind;
    if (strcmp(kind, "abort") == 0) { abort(); }
    if (strcmp(kind, "trap") == 0) { __builtin_trap(); }
    if (strcmp(kind, "breakpoint") == 0) { __debugbreak(); }
    if (strcmp(kind, "overflow") == 0) { exit(overflow(0)); }
    if (strcmp(kind, "fastfail") == 0) { __fastfail(7); }
    if (strcmp(kind, "damaged") == 0) { damageHeap(); }
    if (strcmp(kind, "invalid") == 0) { callLibraryWrongly(); }
    if (strcmp(kind, "heap") == 0) { holdHeapOnAnotherThread(); }
    if (strcmp(kind, "tables") == 0) { changeUnwindTablesOnOtherThreads(); }
    if (strcmp(kind, "registers") == 0) { crashWithDamagedRegisters(); }
    if (strncmp(kind, "queue", 5) == 0) {
        for (int word = 2; word < 16; word++) { ((volatile uintptr_t *)crashQueue)[word] = 16; }
        if (strcmp(kind, "queue abort") == 0) { abort(); }
    }
    crashByOwnMeans(kind);
    *(volatile int *)16 = 1;
}

static void runCrash(void *argument) {
    const Crash *arguments = argument;
    if (arguments->thread[0] != 0) { nameThread(arguments->thread); }
    if (arguments->queue[0] != 0) {
        crashQueue = dispatch_queue_create(arguments->queue, NULL);
        dispatch_sync_f(crashQueue, argument, crash);
    } else {
        crash(argument);
    }
}

#if defined(_WIN32)
static void sayPlace(const char *name, const void *function) {
    char text[128];
    DWORD64 base = 0;
    PRUNTIME_FUNCTION place = RtlLookupFunctionEntry((DWORD64)function, &base, NULL);
    snprintf(text, sizeof(text), "%s %lu\n", name, place != NULL ? place->BeginAddress : 0);
    say(text);
}

static DWORD WINAPI threadMain(void *argument) { runCrash(argument); return 0; }

static void crashOnThreads(Crash *arguments, int count, size_t stack) {
    HANDLE threads[8];
    for (int i = 0; i < count; i++) { threads[i] = CreateThread(NULL, stack, threadMain, arguments, STACK_SIZE_PARAM_IS_A_RESERVATION, NULL); }
    WaitForMultipleObjects((DWORD)count, threads, TRUE, INFINITE);
}
#else
static void *threadMain(void *argument) { runCrash(argument); return NULL; }

static void crashOnThreads(Crash *arguments, int count, size_t stack) {
    pthread_t threads[8];
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, stack);
    for (int i = 0; i < count; i++) { pthread_create(&threads[i], &attributes, threadMain, arguments); }
    for (int i = 0; i < count; i++) { pthread_join(threads[i], NULL); }
}
#endif

void crashThisProcess(const char *markerPath, const char *kind, const char *thread, const char *queue, int threads, const char *mode, const char *report, const char *beginning) {
    prepare();
#if defined(__linux__)
    mallopt(M_ARENA_MAX, 1);
    reportFile = report;
#endif
#if defined(_WIN32)
    if (strcmp(kind, "heap") == 0) { removeSwiftCrashFilter(); }
    if (report[0] != 0) {
        sayPlace("crash", crash);
        sayPlace("runCrash", runCrash);
        sayPlace("overflow", overflow);
        sayPlace("damaged", damageHeap);
        sayPlace("invalid", callLibraryWrongly);
    }
#endif
#if defined(_WIN32) || defined(__linux__)
    if (report[0] != 0 && !armCrashReport(report, beginning)) { say("unarmed"); }
#endif
    Crash arguments = { kind, thread, queue };
    if (strstr(mode, "previous") != NULL) { installPrevious(); }
#if defined(__linux__)
    if (strstr(mode, "returning") != NULL) { signal(SIGSEGV, returningHandler); }
#endif
    if (strstr(mode, "arm") != NULL) { armCrashSignalMarker(markerPath, "28\n3288"); }
    if (strstr(mode, "disarmed") != NULL) { disarmCrashSignalMarker(); }
    if (strstr(mode, "again") != NULL) { armCrashSignalMarker(markerPath, "28\n3288"); }
    if (threads == 0) { runCrash(&arguments); } else { crashOnThreads(&arguments, threads, 64 << 10); }
}
