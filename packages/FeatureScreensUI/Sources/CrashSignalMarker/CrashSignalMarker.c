#if !defined(_WIN32)
#if defined(__linux__)
#define _GNU_SOURCE
#endif
#include "CrashSignalMarker.h"
#include "CrashMarkerText.h"
#if defined(__linux__)
#include "CrashReportLinux.h"
#include <poll.h>
#endif
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#if __has_include(<dispatch/dispatch.h>)
#include <dispatch/dispatch.h>
#else
const char *dispatch_queue_get_label(void *queue);
#define DISPATCH_CURRENT_QUEUE_LABEL NULL
#endif

static const int crashSignals[] = { SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGSYS, SIGTRAP };
#define CRASH_SIGNAL_COUNT (sizeof(crashSignals) / sizeof(crashSignals[0]))

static char crashMarkerPath[PATH_MAX];
static char crashMarkerBundleVersion[64];
static struct sigaction previousCrashActions[CRASH_SIGNAL_COUNT];
static volatile time_t crashClockStart = 0;
static volatile sig_atomic_t crashMarkerArmed = 0;
static volatile sig_atomic_t crashMarkerWritten = 0;
static volatile sig_atomic_t crashMarkerDone = 0;
static volatile sig_atomic_t crashMarkerReadsThreadName = 0;
static pthread_t volatile crashMarkerWriter = 0;
static int crashSignalHandlerInstalled = 0;

static void waitForCrashMarker(void) {
#if defined(__linux__)
    for (int waits = 0; !crashMarkerDone && waits < 400; waits++) {
        poll(NULL, 0, 10);
    }
#else
    for (unsigned long spins = 0; !crashMarkerDone && spins < 200000000UL; spins++) {
    }
#endif
}

static void handleCrashSignal(int signalNumber, siginfo_t *info, void *context) {
    int savedErrno = errno, endingSignal = signalNumber, returnsToTheFault = signalNumber != SIGSYS;
#if defined(__linux__)
    returnsToTheFault = returnsToTheFault && info->si_code > 0;
    endFailedCrashReport();
#endif
    if (crashMarkerArmed && __sync_lock_test_and_set(&crashMarkerWritten, 1) != 0) {
        if (crashMarkerWriter != pthread_self()) {
            waitForCrashMarker();
#if defined(__linux__)
        } else if (!crashMarkerDone) {
            endingSignal = writeCrashReport("");
            crashMarkerDone = 1;
#endif
        }
    } else if (crashMarkerArmed) {
        crashMarkerWriter = pthread_self();
#if defined(__linux__)
        beginCrashReport(signalNumber, info, context);
#endif
        struct timespec now;
        clock_gettime(CLOCK_MONOTONIC, &now);
        char text[512];
        size_t length = appendCrashNumber(text, 0, signalNumber);
        text[length++] = ' ';
        length = appendCrashNumber(text, length, (long long)(now.tv_sec - crashClockStart));
        text[length++] = '\n';
        length = appendCrashLine(text, length, sizeof(text), "bundle ", crashMarkerBundleVersion);
        const char *queueLabel = NULL;
        int fd = open(crashMarkerPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd >= 0) {
            ssize_t written = write(fd, text, length);
            sigset_t faults;
            sigemptyset(&faults);
            sigaddset(&faults, SIGSEGV);
            sigaddset(&faults, SIGBUS);
            pthread_sigmask(SIG_UNBLOCK, &faults, NULL);
            queueLabel = dispatch_queue_get_label(DISPATCH_CURRENT_QUEUE_LABEL);
            length = appendCrashLine(text, 0, sizeof(text), "queue ", queueLabel != NULL ? queueLabel : "");
            written = write(fd, text, length);
            if (crashMarkerReadsThreadName) {
                char threadName[64];
                if (pthread_getname_np(pthread_self(), threadName, sizeof(threadName)) != 0) {
                    threadName[0] = 0;
                }
                char line[96];
                size_t lineLength = appendCrashLine(line, 0, sizeof(line), "thread ", threadName);
                written = write(fd, line, lineLength);
            }
            (void)written;
            close(fd);
        }
#if defined(__linux__)
        writeCrashReport(queueLabel != NULL ? queueLabel : "");
#endif
        crashMarkerDone = 1;
    }
    for (size_t i = 0; i < CRASH_SIGNAL_COUNT; i++) {
        sigaction(crashSignals[i], &previousCrashActions[i], NULL);
    }
    if (!returnsToTheFault || endingSignal != signalNumber) {
        sigset_t unblocked;
        sigemptyset(&unblocked);
        sigaddset(&unblocked, endingSignal);
        pthread_sigmask(SIG_UNBLOCK, &unblocked, NULL);
        raise(endingSignal);
#if defined(__linux__)
        signal(endingSignal, SIG_DFL);
        raise(endingSignal);
#endif
    }
    errno = savedErrno;
}

void armCrashSignalMarker(const char * _Nonnull markerPath, const char * _Nonnull bundleVersion) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    crashClockStart = now.tv_sec;
    crashMarkerWritten = 0;
    crashMarkerDone = 0;
    crashMarkerWriter = 0;
    crashMarkerArmed = 1;
    if (crashSignalHandlerInstalled || (size_t)snprintf(crashMarkerPath, sizeof(crashMarkerPath), "%s", markerPath) >= sizeof(crashMarkerPath)) {
        return;
    }
    snprintf(crashMarkerBundleVersion, sizeof(crashMarkerBundleVersion), "%s", bundleVersion);
    if (__builtin_available(macOS 10.14, *)) {
        crashMarkerReadsThreadName = 1;
    }
    crashSignalHandlerInstalled = 1;
    stack_t currentStack;
    if (sigaltstack(NULL, &currentStack) == 0 && (currentStack.ss_flags & SS_DISABLE) != 0) {
        stack_t alternateStack;
        alternateStack.ss_size = SIGSTKSZ < 65536 ? 65536 : SIGSTKSZ;
        alternateStack.ss_sp = malloc(alternateStack.ss_size);
        alternateStack.ss_flags = 0;
        if (alternateStack.ss_sp != NULL) {
            sigaltstack(&alternateStack, NULL);
        }
    }
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_sigaction = handleCrashSignal;
    action.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigemptyset(&action.sa_mask);
    for (size_t i = 0; i < CRASH_SIGNAL_COUNT; i++) {
        sigaction(crashSignals[i], &action, &previousCrashActions[i]);
    }
}

void disarmCrashSignalMarker(void) {
    crashMarkerArmed = 0;
}
#endif
