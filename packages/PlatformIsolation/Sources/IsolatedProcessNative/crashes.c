#if defined(__linux__) || defined(_WIN32)
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <signal.h>
#define THREAD_LOCAL __declspec(thread)
#else
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdlib.h>
#include <unistd.h>
#define THREAD_LOCAL _Thread_local
#endif
#include "IsolatedProcessNative.h"

static THREAD_LOCAL uint64_t current_request;

#ifdef _WIN32
static HANDLE report;

static void report_culprit(void) {
    uint64_t request = current_request;
    DWORD written = 0;
    if (request) WriteFile(report, &request, sizeof(request), &written, NULL);
}

static LONG WINAPI report_exception(EXCEPTION_POINTERS *exception) {
    report_culprit();
    return EXCEPTION_CONTINUE_SEARCH;
}

static void report_abort(int number) { report_culprit(); }

static void prepare_thread(void) {
    ULONG reserved = 64 << 10;
    if (report) SetThreadStackGuarantee(&reserved);
}

int32_t isolated_process_report_crashes(isolated_process process) {
    if (process.report <= 0) return 0;
    report = (HANDLE)(intptr_t)process.report;
    SetUnhandledExceptionFilter(report_exception);
    return signal(SIGABRT, report_abort) != SIG_ERR;
}
#else
enum { alternate_stack_bytes = 64 << 10 };
static int report = -1;
static pthread_key_t alternate_stack;

static void report_signal(int number, siginfo_t *info, void *context) {
    uint64_t request = current_request;
    if (request && (info->si_code > 0 || info->si_pid == getpid())) (void)!write(report, &request, sizeof(request));
    raise(number);
}

static void release_stack(void *memory) {
    const stack_t none = { .ss_flags = SS_DISABLE };
    if (!sigaltstack(&none, NULL)) free(memory);
}

static void prepare_thread(void) {
    if (report < 0 || pthread_getspecific(alternate_stack)) return;
    stack_t stack = { .ss_sp = malloc(alternate_stack_bytes), .ss_size = alternate_stack_bytes };
    if (!stack.ss_sp) return;
    if (sigaltstack(&stack, NULL)) free(stack.ss_sp);
    else pthread_setspecific(alternate_stack, stack.ss_sp);
}

int32_t isolated_process_report_crashes(isolated_process process) {
    if (process.report <= 0 || pthread_key_create(&alternate_stack, release_stack)) return 0;
    report = (int)process.report;
    struct sigaction action = { .sa_sigaction = report_signal, .sa_flags = SA_SIGINFO | SA_ONSTACK | SA_RESETHAND | SA_NODEFER };
    const int numbers[] = { SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP };
    for (size_t index = 0; index < sizeof(numbers) / sizeof(*numbers); index++) {
        if (sigaction(numbers[index], &action, NULL)) return 0;
    }
    return 1;
}
#endif

void isolated_process_adopt_request(uint64_t request) {
    if (request) prepare_thread();
    current_request = request;
}

uint64_t isolated_process_current_request(void) { return current_request; }
#endif
