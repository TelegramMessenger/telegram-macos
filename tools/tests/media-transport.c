#include "MediaDecodeTransport.h"
#include <BoundedMemoryNative.h>
#include <assert.h>
#include <stdatomic.h>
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

static void setNumber(CFMutableDictionaryRef properties, CFStringRef key, int32_t value) {
    CFNumberRef number = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &value);
    assert(number);
    CFDictionarySetValue(properties, key, number);
    CFRelease(number);
}

static IOSurfaceRef makeSurface(size_t count) {
    const int32_t row = 4096;
    CFMutableDictionaryRef properties = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    assert(properties);
    setNumber(properties, kIOSurfaceWidth, row / 4);
    setNumber(properties, kIOSurfaceHeight, (int32_t)((count + (size_t)row - 1) / (size_t)row));
    setNumber(properties, kIOSurfaceBytesPerElement, 4);
    setNumber(properties, kIOSurfaceBytesPerRow, row);
    setNumber(properties, kIOSurfacePixelFormat, (int32_t)kCVPixelFormatType_32BGRA);
    IOSurfaceRef surface = IOSurfaceCreate(properties);
    CFRelease(properties);
    assert(surface && IOSurfaceGetAllocSize(surface) >= count);
    return surface;
}

static IOSurfaceRef makeSharedBoard(void) {
    IOSurfaceRef board = makeSurface(4096);
    assert(minherit(IOSurfaceGetBaseAddress(board), IOSurfaceGetAllocSize(board), VM_INHERIT_SHARE) == 0);
    return board;
}

static void storeCounters(IOSurfaceRef ring, uint64_t read, uint64_t write) {
    uint8_t *memory = IOSurfaceGetBaseAddress(ring);
    atomic_store((_Atomic uint64_t *)memory, read);
    atomic_store((_Atomic uint64_t *)(memory + 64), write);
}

static bool readMatches(IOSurfaceRef ring, size_t capacity, const uint8_t *expected, size_t count) {
    CFDataRef data = MDRingRead(ring, capacity, count);
    if (!data) return false;
    bool matches = (size_t)CFDataGetLength(data) == count && memcmp(CFDataGetBytePtr(data), expected, count) == 0;
    CFRelease(data);
    return matches;
}

static IOSurfaceRef concurrentRing;

static void *writeSequence(void *unused) {
    (void)unused;
    for (uint64_t value = 0; value < 30000; value++) {
        uint64_t record[2] = {value, ~value};
        if (value % 2 == 0) {
            while (MDRingWriteBytes(concurrentRing, 256, record, sizeof(record)) == 0) sched_yield();
        } else {
            CFDataRef data = CFDataCreate(kCFAllocatorDefault, (const uint8_t *)record, sizeof(record));
            assert(data);
            while (MDRingWrite(concurrentRing, 256, data, 0, sizeof(record)) == 0) sched_yield();
            CFRelease(data);
        }
    }
    return NULL;
}

static void testConcurrentTransfer(void) {
    concurrentRing = makeSurface(MDRingSize(256));
    assert(MDRingInitialize(concurrentRing, 256));
    pthread_t writer;
    assert(pthread_create(&writer, NULL, writeSequence, NULL) == 0);
    for (uint64_t value = 0; value < 30000; value++) {
        CFDataRef data;
        while ((data = MDRingRead(concurrentRing, 256, 2 * sizeof(uint64_t))) == NULL) sched_yield();
        uint64_t record[2];
        assert(CFDataGetLength(data) == sizeof(record));
        CFDataGetBytes(data, CFRangeMake(0, sizeof(record)), (uint8_t *)record);
        CFRelease(data);
        assert(record[0] == value && record[1] == ~value);
    }
    assert(pthread_join(writer, NULL) == 0);
    CFRelease(concurrentRing);
}

static void testRing(void) {
    const size_t capacity = 256;
    IOSurfaceRef ring = makeSurface(MDRingSize(capacity));
    uint8_t input[256];
    for (size_t i = 0; i < sizeof(input); i++) input[i] = (uint8_t)i;
    CFDataRef source = CFDataCreate(kCFAllocatorDefault, input, sizeof(input));
    assert(source);
    assert(MDRingSize(255) == 0 && MDRingSize(128) == 0 && MDRingSize(2 * 1024 * 1024) == 0);
    assert(MDRingInitialize(ring, capacity));
    assert(!MDRingInitialize(ring, 255));
    assert(MDRingWrite(ring, capacity, source, 0, 200) == 200);
    assert(MDRingWrite(ring, capacity, source, 0, 100) == 0);
    assert(readMatches(ring, capacity, input, 200));
    assert(MDRingWrite(ring, capacity, source, 0, 200) == 200);
    assert(readMatches(ring, capacity, input, 200));
    assert(MDRingRead(ring, capacity, 1) == NULL);
    assert(MDRingRead(ring, capacity, 0) == NULL);
    assert(MDRingWrite(ring, capacity, source, 0, 0) == 0);
    assert(MDRingWrite(ring, capacity, source, 0, SIZE_MAX) == 0);
    assert(MDRingWrite(ring, capacity, source, 200, 57) == 0);
    assert(MDRingWrite(ring, capacity, source, 257, 1) == 0);
    assert(MDRingWrite(ring, capacity, source, SIZE_MAX, 1) == 0);
    assert(MDRingWriteBytes(ring, capacity, NULL, 1) == 0);
    assert(MDRingWriteBytes(ring, capacity, input, SIZE_MAX) == 0);
    assert(MDRingWriteBytes(ring, capacity, input, capacity + 1) == 0);
    assert(MDRingRead(ring, capacity, SIZE_MAX) == NULL);
    assert(MDRingWrite(ring, capacity, source, 56, 200) == 200);
    assert(readMatches(ring, capacity, input + 56, 200));
    storeCounters(ring, UINT64_MAX - 127, UINT64_MAX - 127);
    assert(MDRingWrite(ring, capacity, source, 0, 256) == 256);
    assert(MDRingWrite(ring, capacity, source, 0, 1) == 0);
    assert(readMatches(ring, capacity, input, 256));
    storeCounters(ring, UINT64_MAX - 127, UINT64_MAX - 127);
    assert(MDRingWriteBytes(ring, capacity, input, 256) == 256);
    assert(readMatches(ring, capacity, input, 256));
    storeCounters(ring, 0, 257);
    assert(MDRingRead(ring, capacity, 1) == NULL);
    assert(MDRingWrite(ring, capacity, source, 0, 1) == 0);
    assert(MDRingWriteBytes(ring, capacity, input, 1) == 0);
    CFRelease(ring);

    IOSurfaceRef small = makeSurface(4096);
    size_t oversized = 1024 * 1024;
    assert(MDRingSize(oversized) > IOSurfaceGetAllocSize(small));
    assert(!MDRingInitialize(small, oversized));
    assert(MDRingWrite(small, oversized, source, 0, 1) == 0);
    assert(MDRingWriteBytes(small, oversized, input, 1) == 0);
    assert(MDRingRead(small, oversized, 1) == NULL);
    CFRelease(small);
    CFRelease(source);
}

static int runChild(void (^body)(void)) {
    pid_t child = fork();
    assert(child >= 0);
    if (child == 0) {
        if (!MDCrashInstall()) _exit(1);
        body();
        _exit(2);
    }
    int status;
    assert(waitpid(child, &status, 0) == child);
    return status;
}

static void assertAborted(int status) {
    assert(WIFEXITED(status) && WEXITSTATUS(status) == 128 + SIGABRT);
}

static void testCrashAttribution(bool resetHandlers) {
    IOSurfaceRef board = makeSharedBoard();
    int status = runChild(^{
        if (resetHandlers) signal(SIGABRT, SIG_DFL);
        BMWordStore(board, 0, 1);
        MDCrashEnter(board, 0);
        raise(SIGABRT);
    });
    assertAborted(status);
    assert(BMWordLoad(board, 0) == 2);
    assert(BMWordLoad(board, 4) == 0);
    CFRelease(board);
}

static IOSurfaceRef workerBoard;

static void *crashWorker(void *ownMarker) {
    if (ownMarker) MDCrashEnter(workerBoard, 4);
    raise(SIGABRT);
    return NULL;
}

static void testWorkerCrashAttribution(bool ownMarker) {
    IOSurfaceRef board = makeSharedBoard();
    workerBoard = board;
    int status = runChild(^{
        BMWordStore(board, 0, 1);
        BMWordStore(board, 4, 1);
        MDCrashEnter(board, 0);
        pthread_t worker;
        if (pthread_create(&worker, NULL, crashWorker, ownMarker ? (void *)1 : NULL) != 0) _exit(1);
        pthread_join(worker, NULL);
    });
    assertAborted(status);
    assert(BMWordLoad(board, 0) == 1);
    assert(BMWordLoad(board, 4) == (ownMarker ? 2u : 1u));
    CFRelease(board);
}

static void testLeaveRestoresPrevious(bool nested) {
    IOSurfaceRef board = makeSharedBoard();
    int status = runChild(^{
        BMWordStore(board, 0, 1);
        BMWordStore(board, 4, 1);
        uintptr_t outer = MDCrashEnter(board, 0);
        uintptr_t inner = MDCrashEnter(board, 4);
        MDCrashLeave(inner);
        if (!nested) MDCrashLeave(outer);
        raise(SIGABRT);
    });
    assertAborted(status);
    assert(BMWordLoad(board, 0) == (nested ? 2u : 1u));
    assert(BMWordLoad(board, 4) == 1);
    CFRelease(board);
}

static void testInvalidMarkerIsIgnored(size_t offset) {
    IOSurfaceRef board = makeSharedBoard();
    int status = runChild(^{
        BMWordStore(board, 0, 1);
        MDCrashEnter(board, 0);
        MDCrashEnter(offset == SIZE_MAX ? NULL : board, offset);
        raise(SIGABRT);
    });
    assertAborted(status);
    assert(BMWordLoad(board, 0) == 1);
    CFRelease(board);
}

int main(void) {
    testRing();
    testConcurrentTransfer();
    testCrashAttribution(false);
    testCrashAttribution(true);
    testWorkerCrashAttribution(false);
    testWorkerCrashAttribution(true);
    testLeaveRestoresPrevious(true);
    testLeaveRestoresPrevious(false);
    testInvalidMarkerIsIgnored(2);
    testInvalidMarkerIsIgnored(1 << 20);
    testInvalidMarkerIsIgnored(SIZE_MAX);
    puts("media transport: ring integrity, concurrent transfer, and 9 crash attribution cases passed");
    return 0;
}
