#include "MediaDecodeTransport.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

static void *concurrentRing;

static void *writeSequence(void *unused) {
    (void)unused;
    for (uint64_t value = 0; value < 30000; value++) {
        uint64_t record[2] = {value, ~value};
        while (MDRingWrite(concurrentRing, MDRingSize(256), 256, record, sizeof(record)) == 0) sched_yield();
    }
    return NULL;
}

static void testConcurrentTransfer(void) {
    concurrentRing = calloc(1, MDRingSize(256));
    assert(MDRingInitialize(concurrentRing, MDRingSize(256), 256));
    pthread_t writer;
    assert(pthread_create(&writer, NULL, writeSequence, NULL) == 0);
    for (uint64_t value = 0; value < 30000; value++) {
        uint64_t record[2];
        while (MDRingRead(concurrentRing, MDRingSize(256), 256, record, sizeof(record)) == 0) sched_yield();
        assert(record[0] == value && record[1] == ~value);
    }
    assert(pthread_join(writer, NULL) == 0);
    free(concurrentRing);
}

static void testCrashAttribution(bool resetHandlers) {
    uint32_t *board = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANON, -1, 0);
    assert(board != MAP_FAILED);
    pid_t child = fork();
    assert(child >= 0);
    if (child == 0) {
        if (!MDCrashInstall()) _exit(1);
        if (resetHandlers) {
            signal(SIGABRT, SIG_DFL);
        }
        MDAtomicStore32(board, 1);
        MDCrashEnter(board);
        raise(SIGABRT);
        _exit(2);
    }
    int status;
    assert(waitpid(child, &status, 0) == child);
    assert(WIFEXITED(status) && WEXITSTATUS(status) == 128 + SIGABRT);
    assert(MDAtomicLoad32(board) == 2);
    assert(MDAtomicLoad32(board + 1) == 0);
    munmap(board, 4096);
}

static void *crashWorker(void *marker) {
    if (marker) MDCrashEnter(marker);
    raise(SIGABRT);
    return NULL;
}

static void testWorkerCrashAttribution(bool ownMarker, bool leave) {
    uint32_t *board = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANON, -1, 0);
    assert(board != MAP_FAILED);
    pid_t child = fork();
    assert(child >= 0);
    if (child == 0) {
        if (!MDCrashInstall()) _exit(1);
        MDAtomicStore32(board, 1);
        MDCrashWorkerEnter(board);
        if (leave) MDCrashWorkerLeave();
        pthread_t worker;
        assert(pthread_create(&worker, NULL, crashWorker, ownMarker ? board + 1 : NULL) == 0);
        pthread_join(worker, NULL);
        _exit(2);
    }
    int status;
    assert(waitpid(child, &status, 0) == child);
    assert(WIFEXITED(status) && WEXITSTATUS(status) == 128 + SIGABRT);
    assert(MDAtomicLoad32(board) == (ownMarker || leave ? 1u : 3u));
    assert(MDAtomicLoad32(board + 1) == (ownMarker ? 2u : 0u));
    munmap(board, 4096);
}

int main(void) {
    const size_t capacity = 256;
    size_t size = MDRingSize(capacity);
    void *ring = calloc(1, size);
    uint8_t input[256], output[256];
    for (size_t i = 0; i < sizeof(input); i++) input[i] = (uint8_t)i;
    assert(MDRingInitialize(ring, size, capacity));
    assert(!MDRingInitialize(ring, size, 255));
    assert(MDRingWrite(ring, size, capacity, input, 200) == 200);
    assert(MDRingWrite(ring, size, capacity, input, 100) == 0);
    assert(MDRingRead(ring, size, capacity, output, 200) == 200);
    assert(memcmp(input, output, 200) == 0);
    assert(MDRingWrite(ring, size, capacity, input, 200) == 200);
    assert(MDRingRead(ring, size, capacity, output, 200) == 200);
    assert(memcmp(input, output, 200) == 0);
    assert(MDRingRead(ring, size, capacity, output, 1) == 0);
    assert(MDRingWrite(ring, size - 1, capacity, input, 1) == 0);
    assert(MDRingWrite(ring, size, capacity, input, SIZE_MAX) == 0);
    assert(MDRingRead(ring, size, capacity, output, SIZE_MAX) == 0);
    MDAtomicStore64(ring, UINT64_MAX - 127);
    MDAtomicStore64((uint8_t *)ring + 64, UINT64_MAX - 127);
    assert(MDRingWrite(ring, size, capacity, input, 256) == 256);
    assert(MDRingRead(ring, size, capacity, output, 256) == 256);
    assert(memcmp(input, output, 256) == 0);
    MDAtomicStore64(ring, 0);
    MDAtomicStore64((uint8_t *)ring + 64, 257);
    assert(MDRingRead(ring, size, capacity, output, 1) == 0);
    assert(MDRingWrite(ring, size, capacity, input, 1) == 0);
    free(ring);
    testConcurrentTransfer();
    testCrashAttribution(false);
    testCrashAttribution(true);
    testWorkerCrashAttribution(false, false);
    testWorkerCrashAttribution(true, false);
    testWorkerCrashAttribution(false, true);
    puts("media transport: ring integrity, concurrent transfer, and 5 crash attribution cases passed");
    return 0;
}
