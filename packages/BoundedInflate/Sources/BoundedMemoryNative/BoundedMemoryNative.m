#import "BoundedMemoryNative.h"
#import <Foundation/Foundation.h>
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static CFDataRef BMRetainedData(NSData *data) {
#if __has_feature(objc_arc)
    return (__bridge_retained CFDataRef)data;
#else
    return (CFDataRef)data;
#endif
}

static CFDataRef BMDataOwningMemory(void *memory, size_t count) {
    return BMRetainedData([[NSData alloc] initWithBytesNoCopy:memory length:count freeWhenDone:YES]);
}

static bool BMRangeWithin(size_t offset, size_t count, size_t size) {
    return offset <= size && count <= size - offset;
}

static uint8_t *BMSurfaceBytes(IOSurfaceRef surface, size_t offset, size_t count) {
    uint8_t *base = IOSurfaceGetBaseAddress(surface);
    if (!base || !BMRangeWithin(offset, count, IOSurfaceGetAllocSize(surface))) return NULL;
    return base + offset;
}

bool BMWordValid(IOSurfaceRef surface, size_t offset) {
    return offset % sizeof(uint32_t) == 0 && BMSurfaceBytes(surface, offset, sizeof(uint32_t)) != NULL;
}

uint32_t *BMWordAddress(IOSurfaceRef surface, size_t offset) {
    if (offset % sizeof(uint32_t) != 0) return NULL;
    return (uint32_t *)BMSurfaceBytes(surface, offset, sizeof(uint32_t));
}

uint32_t BMWordLoad(IOSurfaceRef surface, size_t offset) {
    uint32_t *word = BMWordAddress(surface, offset);
    return word ? atomic_load_explicit((_Atomic uint32_t *)word, memory_order_acquire) : 0;
}

bool BMWordStore(IOSurfaceRef surface, size_t offset, uint32_t value) {
    uint32_t *word = BMWordAddress(surface, offset);
    if (!word) return false;
    atomic_store_explicit((_Atomic uint32_t *)word, value, memory_order_release);
    return true;
}

static pthread_key_t BMMarkerKey;
static pthread_key_t BMStackKey;
static bool BMKeysCreated;
static pthread_once_t BMKeysOnce = PTHREAD_ONCE_INIT;
static _Atomic bool BMInstalled;
static _Atomic uint32_t BMCulprit = 2;
static _Atomic(uint32_t *) BMUnattributed;
static const size_t BMAlternateStackSize = 128 * 1024;

static void BMFreeStack(void *memory) {
    stack_t disabled = {0};
    disabled.ss_flags = SS_DISABLE;
    sigaltstack(&disabled, NULL);
    free(memory);
}

static void BMCreateKeys(void) {
    BMKeysCreated = pthread_key_create(&BMMarkerKey, NULL) == 0 && pthread_key_create(&BMStackKey, BMFreeStack) == 0;
}

static void BMFatalSignal(int number) {
    uint32_t *marker = BMKeysCreated ? pthread_getspecific(BMMarkerKey) : NULL;
    if (!marker) marker = atomic_load_explicit(&BMUnattributed, memory_order_acquire);
    if (marker) atomic_store_explicit((_Atomic uint32_t *)marker, atomic_load_explicit(&BMCulprit, memory_order_relaxed), memory_order_release);
    signal(number, SIG_DFL);
    raise(number);
}

bool BMCrashInstall(uint32_t culprit) {
    pthread_once(&BMKeysOnce, BMCreateKeys);
    if (!BMKeysCreated) return false;
    atomic_store_explicit(&BMCulprit, culprit, memory_order_relaxed);
    atomic_store_explicit(&BMInstalled, true, memory_order_release);
    const int signals[] = {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP, SIGSYS};
    struct sigaction action = {0};
    action.sa_handler = BMFatalSignal;
    action.sa_flags = SA_ONSTACK;
    sigemptyset(&action.sa_mask);
    bool installed = true;
    for (size_t index = 0; index < sizeof(signals) / sizeof(signals[0]); index++) {
        if (sigaction(signals[index], &action, NULL) != 0) installed = false;
    }
    return installed;
}

bool BMCrashInstalled(void) {
    return atomic_load_explicit(&BMInstalled, memory_order_acquire);
}

bool BMCrashSetUnattributed(IOSurfaceRef surface, size_t offset) {
    static IOSurfaceRef retained;
    uint32_t *marker = BMWordAddress(surface, offset);
    if (!marker || retained) return false;
    retained = (IOSurfaceRef)CFRetain(surface);
    atomic_store_explicit(&BMUnattributed, marker, memory_order_release);
    return true;
}

static void BMCrashPrepareThread(void) {
    if (!BMCrashInstalled() || pthread_getspecific(BMStackKey)) return;
    void *memory = malloc(BMAlternateStackSize);
    if (!memory) return;
    stack_t stack = { .ss_sp = memory, .ss_size = BMAlternateStackSize, .ss_flags = 0 };
    if (sigaltstack(&stack, NULL) == 0) pthread_setspecific(BMStackKey, memory);
    else free(memory);
}

uintptr_t BMCrashEnter(IOSurfaceRef surface, size_t offset) {
    pthread_once(&BMKeysOnce, BMCreateKeys);
    if (!BMKeysCreated) return 0;
    void *previous = pthread_getspecific(BMMarkerKey);
    uint32_t *marker = surface ? BMWordAddress(surface, offset) : NULL;
    if (marker) BMCrashPrepareThread();
    pthread_setspecific(BMMarkerKey, marker);
    return (uintptr_t)previous;
}

uintptr_t BMCrashCurrent(void) {
    pthread_once(&BMKeysOnce, BMCreateKeys);
    return BMKeysCreated ? (uintptr_t)pthread_getspecific(BMMarkerKey) : 0;
}

uintptr_t BMCrashContinue(uintptr_t marker) {
    uintptr_t previous = BMCrashCurrent();
    BMCrashPrepareThread();
    BMCrashLeave(marker);
    return previous;
}

void BMCrashLeave(uintptr_t previous) {
    if (BMKeysCreated) pthread_setspecific(BMMarkerKey, (void *)previous);
}

ptrdiff_t BMSurfaceCapacity(IOSurface *surface) {
    IOSurfaceRef ref = (__bridge IOSurfaceRef)surface;
    size_t size = IOSurfaceGetAllocSize(ref);
    return size <= PTRDIFF_MAX && IOSurfaceGetBaseAddress(ref) ? (ptrdiff_t)size : -1;
}

ptrdiff_t BMSurfacePlaneOffset(IOSurfaceRef surface, size_t plane) {
    uintptr_t base = (uintptr_t)IOSurfaceGetBaseAddress(surface);
    uintptr_t address = (uintptr_t)IOSurfaceGetBaseAddressOfPlane(surface, plane);
    size_t size = IOSurfaceGetAllocSize(surface);
    if (!base || address < base || address - base >= size || size > PTRDIFF_MAX) return -1;
    return (ptrdiff_t)(address - base);
}

bool BMSurfaceZero(IOSurfaceRef surface, size_t offset, size_t count) {
    uint8_t *target = BMSurfaceBytes(surface, offset, count);
    if (!target) return false;
    memset(target, 0, count);
    return true;
}

static const uint8_t *BMDataBytes(CFDataRef data, size_t offset, size_t count) {
    CFIndex length = CFDataGetLength(data);
    if (length < 0 || !BMRangeWithin(offset, count, (size_t)length)) return NULL;
    if (count == 0) return (const uint8_t *)"";
    const uint8_t *base = CFDataGetBytePtr(data);
    return base ? base + offset : NULL;
}

bool BMSurfaceWrite(IOSurfaceRef surface, size_t offset, CFDataRef data, size_t sourceOffset, size_t count) {
    const uint8_t *source = BMDataBytes(data, sourceOffset, count);
    uint8_t *target = BMSurfaceBytes(surface, offset, count);
    if (!source || !target) return false;
    if (count) memmove(target, source, count);
    return true;
}

static bool BMRowsLength(size_t row, size_t rowBytes, size_t rows, size_t *length) {
    if (rows == 0 || rowBytes == 0 || row < rowBytes) return false;
    size_t leading;
    if (__builtin_mul_overflow(row, rows - 1, &leading)) return false;
    return !__builtin_add_overflow(leading, rowBytes, length);
}

bool BMSurfaceWriteRows(IOSurfaceRef surface, size_t offset, size_t targetRow, CFDataRef data, size_t sourceOffset, size_t sourceRow, size_t rowBytes, size_t rows) {
    size_t sourceLength, targetLength;
    if (!BMRowsLength(sourceRow, rowBytes, rows, &sourceLength) || __builtin_mul_overflow(targetRow, rows, &targetLength) || targetRow < rowBytes) return false;
    const uint8_t *source = BMDataBytes(data, sourceOffset, sourceLength);
    uint8_t *target = BMSurfaceBytes(surface, offset, targetLength);
    if (!source || !target) return false;
    if (sourceRow == rowBytes && targetRow == rowBytes) {
        memmove(target, source, targetLength);
        return true;
    }
    if ((uintptr_t)source < (uintptr_t)(target + targetLength) && (uintptr_t)target < (uintptr_t)(source + sourceLength)) {
        CFDataRef snapshot = BMBytesCreateRows(NULL, data, sourceOffset, sourceRow, rowBytes, rows, targetRow);
        if (!snapshot) return false;
        CFDataGetBytes(snapshot, CFRangeMake(0, (CFIndex)targetLength), target);
        CFRelease(snapshot);
        return true;
    }
    for (size_t index = 0; index < rows; index++) {
        memcpy(target + index * targetRow, source + index * sourceRow, rowBytes);
        if (targetRow > rowBytes) memset(target + index * targetRow + rowBytes, 0, targetRow - rowBytes);
    }
    return true;
}

CFDataRef BMSurfaceCopyBytes(IOSurfaceRef surface, size_t offset, size_t count) {
    if (count > LONG_MAX) return NULL;
    const uint8_t *source = BMSurfaceBytes(surface, offset, count);
    if (!source || count == 0) return NULL;
    uint8_t *memory = malloc(count);
    if (!memory) return NULL;
    memcpy(memory, source, count);
    return BMDataOwningMemory(memory, count);
}

typedef struct {
    IOSurfaceRef surface;
    bool useCount;
} BMSurfaceOwner;

static BMSurfaceOwner *BMSurfaceOwnerCreate(IOSurfaceRef surface, bool useCount) {
    BMSurfaceOwner *owner = malloc(sizeof(BMSurfaceOwner));
    if (!owner) return NULL;
    owner->surface = (IOSurfaceRef)CFRetain(surface);
    owner->useCount = useCount;
    if (useCount) IOSurfaceIncrementUseCount(surface);
    return owner;
}

static void BMSurfaceOwnerRelease(BMSurfaceOwner *owner) {
    if (owner->useCount) IOSurfaceDecrementUseCount(owner->surface);
    CFRelease(owner->surface);
    free(owner);
}

static dispatch_queue_t BMSurfaceReleaseQueue(void) {
    static dispatch_once_t once;
    static dispatch_queue_t queue;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("org.telegram.BoundedMemory.surfaceRelease", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    });
    return queue;
}

static void BMSurfaceUnlockAndRelease(void *context) {
    IOSurfaceRef surface = context;
    IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL);
    CFRelease(surface);
}

static void BMSurfaceReleaseData(IOSurfaceRef surface, bool useCount, bool readLock) {
    if (readLock) {
        if (pthread_main_np()) {
            dispatch_async_f(BMSurfaceReleaseQueue(), surface, BMSurfaceUnlockAndRelease);
        } else {
            BMSurfaceUnlockAndRelease(surface);
        }
    } else {
        if (useCount) IOSurfaceDecrementUseCount(surface);
        CFRelease(surface);
    }
}

static CFDataRef BMSurfaceData(IOSurfaceRef surface, size_t offset, size_t count, bool useCount, bool readLock) {
    if (count == 0 || count > LONG_MAX) return NULL;
    if (readLock && (!BMRangeWithin(offset, count, IOSurfaceGetAllocSize(surface)) ||
                     IOSurfaceLock(surface, kIOSurfaceLockReadOnly, NULL) != KERN_SUCCESS)) return NULL;
    uint8_t *bytes = BMSurfaceBytes(surface, offset, count);
    if (!bytes) {
        if (readLock) IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL);
        return NULL;
    }
    CFRetain(surface);
    if (useCount) IOSurfaceIncrementUseCount(surface);
    NSData *data = [[NSData alloc] initWithBytesNoCopy:bytes length:count deallocator:^(void *pointer, NSUInteger length) {
        BMSurfaceReleaseData(surface, useCount, readLock);
    }];
    if (!data) BMSurfaceReleaseData(surface, useCount, readLock);
    return BMRetainedData(data);
}

CFDataRef BMSurfaceCreateBytesNoCopy(IOSurfaceRef surface, size_t offset, size_t count, bool useCount) {
    return BMSurfaceData(surface, offset, count, useCount, false);
}

CFDataRef BMSurfaceCreateReadOnlyBytes(IOSurfaceRef surface, size_t count) {
    return BMSurfaceData(surface, 0, count, false, true);
}

static void BMSurfaceProviderRelease(void *info, const void *data, size_t size) {
    (void)data;
    (void)size;
    BMSurfaceOwnerRelease(info);
}

CGDataProviderRef BMSurfaceCreateDataProvider(IOSurfaceRef surface, size_t offset, size_t count, bool useCount) {
    if (count == 0) return NULL;
    uint8_t *bytes = BMSurfaceBytes(surface, offset, count);
    if (!bytes) return NULL;
    BMSurfaceOwner *owner = BMSurfaceOwnerCreate(surface, useCount);
    if (!owner) return NULL;
    CGDataProviderRef provider = CGDataProviderCreateWithData(owner, bytes, count, BMSurfaceProviderRelease);
    if (!provider) BMSurfaceOwnerRelease(owner);
    return provider;
}

static bool BMBitmapLength(size_t width, size_t height, size_t bytesPerRow, size_t *length) {
    if (width == 0 || height == 0 || bytesPerRow == 0) return false;
    return !__builtin_mul_overflow(bytesPerRow, height, length);
}

static void BMReleaseOwnerContext(void *info, void *data) {
    (void)data;
    BMSurfaceOwnerRelease(info);
}

CGContextRef BMSurfaceCreateBitmapContext(IOSurfaceRef surface, size_t offset, size_t width, size_t height, size_t bitsPerComponent, size_t bytesPerRow, CGColorSpaceRef space, uint32_t bitmapInfo) {
    size_t length;
    if (!BMBitmapLength(width, height, bytesPerRow, &length)) return NULL;
    uint8_t *bytes = BMSurfaceBytes(surface, offset, length);
    if (!bytes) return NULL;
    BMSurfaceOwner *owner = BMSurfaceOwnerCreate(surface, false);
    if (!owner) return NULL;
    return CGBitmapContextCreateWithData(bytes, width, height, bitsPerComponent, bytesPerRow, space, bitmapInfo, BMReleaseOwnerContext, owner);
}

CVPixelBufferRef BMPixelBufferCreateWithSurface(IOSurfaceRef surface, CFDictionaryRef attributes) {
    CVPixelBufferRef buffer = NULL;
    if (CVPixelBufferCreateWithIOSurface(kCFAllocatorDefault, surface, attributes, &buffer) != kCVReturnSuccess) return NULL;
    return buffer;
}

static CFDataRef BMBytesCreateZeroed(size_t count, CFDataRef prefix) {
    size_t prefixCount = prefix ? (size_t)CFDataGetLength(prefix) : 0;
    if (count == 0 || count > LONG_MAX || prefixCount > count) return NULL;
    uint8_t *memory = calloc(count, 1);
    if (!memory) return NULL;
    if (prefixCount) CFDataGetBytes(prefix, CFRangeMake(0, (CFIndex)prefixCount), memory);
    return BMDataOwningMemory(memory, count);
}

static void BMReleaseDataContext(void *info, void *data) {
    (void)data;
    CFRelease(info);
}

CFDataRef BMBytesRender(CFDataRef prefix, size_t width, size_t height, size_t bitsPerComponent, size_t bytesPerRow, CGColorSpaceRef space, uint32_t bitmapInfo, size_t limit, bool (^draw)(CGContextRef context)) {
    size_t prefixCount = prefix ? (size_t)CFDataGetLength(prefix) : 0;
    size_t pixels, total;
    if (!BMBitmapLength(width, height, bytesPerRow, &pixels) || __builtin_add_overflow(prefixCount, pixels, &total) || total > limit) return NULL;
    CFDataRef data = BMBytesCreateZeroed(total, prefix);
    if (!data) return NULL;
    uint8_t *bytes = (uint8_t *)CFDataGetBytePtr(data);
    CGContextRef context = bytes ? CGBitmapContextCreateWithData(bytes + prefixCount, width, height, bitsPerComponent, bytesPerRow, space, bitmapInfo, BMReleaseDataContext, (void *)CFRetain(data)) : NULL;
    if (!context) {
        CFRelease(data);
        return NULL;
    }
    bool drawn = draw(context);
    CGContextRelease(context);
    if (!drawn) {
        CFRelease(data);
        return NULL;
    }
    return data;
}

CFDataRef BMBytesCreateRows(CFDataRef prefix, CFDataRef source, size_t sourceOffset, size_t sourceRow, size_t rowBytes, size_t rows, size_t targetRow) {
    size_t prefixCount = prefix ? (size_t)CFDataGetLength(prefix) : 0;
    size_t sourceLength, pixels, total;
    if (!BMRowsLength(sourceRow, rowBytes, rows, &sourceLength) || targetRow < rowBytes || __builtin_mul_overflow(targetRow, rows, &pixels) || __builtin_add_overflow(prefixCount, pixels, &total) || total == 0 || total > LONG_MAX) return NULL;
    const uint8_t *bytes = BMDataBytes(source, sourceOffset, sourceLength);
    if (!bytes) return NULL;
    uint8_t *memory = malloc(total);
    if (!memory) return NULL;
    if (prefixCount) CFDataGetBytes(prefix, CFRangeMake(0, (CFIndex)prefixCount), memory);
    uint8_t *target = memory + prefixCount;
    if (sourceRow == rowBytes && targetRow == rowBytes) {
        memcpy(target, bytes, pixels);
    } else {
        for (size_t index = 0; index < rows; index++) {
            memcpy(target + index * targetRow, bytes + index * sourceRow, rowBytes);
            if (targetRow > rowBytes) memset(target + index * targetRow + rowBytes, 0, targetRow - rowBytes);
        }
    }
    return BMDataOwningMemory(memory, total);
}

CFDataRef BMBytesCreateFromFile(int descriptor, size_t count, bool positional) {
    if (descriptor < 0 || count == 0 || count > LONG_MAX) return NULL;
    uint8_t *memory = malloc(count);
    if (!memory) return NULL;
    size_t offset = 0;
    while (offset < count) {
        ssize_t received = positional ? pread(descriptor, memory + offset, count - offset, (off_t)offset) : read(descriptor, memory + offset, count - offset);
        if (received < 0 && errno == EINTR) continue;
        if (received <= 0) {
            free(memory);
            return NULL;
        }
        offset += (size_t)received;
    }
    return BMDataOwningMemory(memory, count);
}

static void BMDataProviderRelease(void *info, const void *data, size_t size) {
    (void)data;
    (void)size;
    CFRelease(info);
}

CGDataProviderRef BMBytesCreateDataProvider(CFDataRef data, size_t offset, size_t count) {
    if (count == 0) return NULL;
    const uint8_t *bytes = BMDataBytes(data, offset, count);
    if (!bytes) return NULL;
    CGDataProviderRef provider = CGDataProviderCreateWithData((void *)CFRetain(data), bytes, count, BMDataProviderRelease);
    if (!provider) CFRelease(data);
    return provider;
}

void *BMContextFromToken(uintptr_t token) {
    return (void *)token;
}

uintptr_t BMContextToken(const void *context) {
    return (uintptr_t)context;
}
