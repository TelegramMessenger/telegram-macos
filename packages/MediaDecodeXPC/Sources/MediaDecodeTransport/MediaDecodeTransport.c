#include "MediaDecodeTransport.h"
#include <BoundedMemoryNative.h>
#include <Accelerate/Accelerate.h>
#include <math.h>
#include <errno.h>

#pragma STDC FP_CONTRACT OFF
#include <stdatomic.h>
#include <string.h>
#include <signal.h>
#include <pthread.h>
#include <stdlib.h>
#include <unistd.h>

static const size_t MDHeaderSize = 128;

size_t MDRingSize(size_t capacity) {
    if (capacity < 256 || capacity > 1024 * 1024 || (capacity & (capacity - 1)) != 0) return 0;
    return MDHeaderSize + capacity;
}

static uint8_t *MDValidRing(IOSurfaceRef ring, size_t capacity) {
    size_t required = MDRingSize(capacity);
    if (!required || IOSurfaceGetAllocSize(ring) < required) return NULL;
    uint8_t *memory = IOSurfaceGetBaseAddress(ring);
    if (!memory || (uintptr_t)memory % _Alignof(_Atomic uint64_t) != 0) return NULL;
    return memory;
}

bool MDRingInitialize(IOSurfaceRef ring, size_t capacity) {
    uint8_t *memory = MDValidRing(ring, capacity);
    if (!memory) return false;
    atomic_init((_Atomic uint64_t *)memory, 0);
    atomic_init((_Atomic uint64_t *)(memory + 64), 0);
    return atomic_is_lock_free((_Atomic uint64_t *)memory);
}

size_t MDRingWriteBytes(IOSurfaceRef ring, size_t capacity, const void *source, size_t count) {
    uint8_t *memory = MDValidRing(ring, capacity);
    if (!memory || !source || count > capacity) return 0;
    _Atomic uint64_t *read = (_Atomic uint64_t *)memory;
    _Atomic uint64_t *write = (_Atomic uint64_t *)(memory + 64);
    uint64_t tail = atomic_load_explicit(read, memory_order_acquire);
    uint64_t head = atomic_load_explicit(write, memory_order_relaxed);
    uint64_t used = head - tail;
    if (used > capacity || count > capacity - used) return 0;
    size_t start = (size_t)(head & (capacity - 1));
    size_t first = count < capacity - start ? count : capacity - start;
    memcpy(memory + MDHeaderSize + start, source, first);
    memcpy(memory + MDHeaderSize, (const uint8_t *)source + first, count - first);
    atomic_store_explicit(write, head + count, memory_order_release);
    return count;
}

size_t MDRingWrite(IOSurfaceRef ring, size_t capacity, CFDataRef data, size_t offset, size_t count) {
    CFIndex length = CFDataGetLength(data);
    if (length < 0 || offset > (size_t)length || count > (size_t)length - offset || count == 0) return 0;
    const uint8_t *bytes = CFDataGetBytePtr(data);
    return bytes ? MDRingWriteBytes(ring, capacity, bytes + offset, count) : 0;
}

CFDataRef MDRingRead(IOSurfaceRef ring, size_t capacity, size_t count) {
    uint8_t *memory = MDValidRing(ring, capacity);
    if (!memory || count == 0 || count > capacity) return NULL;
    _Atomic uint64_t *read = (_Atomic uint64_t *)memory;
    _Atomic uint64_t *write = (_Atomic uint64_t *)(memory + 64);
    uint64_t tail = atomic_load_explicit(read, memory_order_relaxed);
    uint64_t head = atomic_load_explicit(write, memory_order_acquire);
    uint64_t available = head - tail;
    if (available > capacity || count > available) return NULL;
    uint8_t *destination = malloc(count);
    if (!destination) return NULL;
    size_t start = (size_t)(tail & (capacity - 1));
    size_t first = count < capacity - start ? count : capacity - start;
    memcpy(destination, memory + MDHeaderSize + start, first);
    memcpy(destination + first, memory + MDHeaderSize, count - first);
    CFDataRef data = MDDataCreateTakingBytes(destination, count);
    if (!data) return NULL;
    atomic_store_explicit(read, tail + count, memory_order_release);
    return data;
}

int64_t MDSurfacePlaneOffset(IOSurfaceRef surface, size_t plane) {
    uintptr_t base = (uintptr_t)IOSurfaceGetBaseAddress(surface);
    uintptr_t address = (uintptr_t)IOSurfaceGetBaseAddressOfPlane(surface, plane);
    size_t size = IOSurfaceGetAllocSize(surface);
    if (!base || address < base || address - base >= size || size > INT64_MAX) return -1;
    return (int64_t)(address - base);
}

static bool MDPixelRowsFit(CVPixelBufferRef buffer, size_t rowBytes, size_t height) {
    size_t stride = CVPixelBufferGetBytesPerRow(buffer);
    size_t size = CVPixelBufferGetDataSize(buffer);
    size_t leading;
    if (stride < rowBytes || height == 0 || __builtin_mul_overflow(stride, height - 1, &leading)) return false;
    return !CVPixelBufferIsPlanar(buffer) && leading <= size && rowBytes <= size - leading;
}

bool MDPixelBufferCopyBGRA(CVPixelBufferRef source, CVPixelBufferRef destination) {
    size_t width = CVPixelBufferGetWidth(source);
    size_t height = CVPixelBufferGetHeight(source);
    size_t rowBytes;
    if (width == 0 || height == 0 || __builtin_mul_overflow(width, (size_t)4, &rowBytes)) return false;
    if (CVPixelBufferGetWidth(destination) < width || CVPixelBufferGetHeight(destination) < height) return false;
    if (CVPixelBufferLockBaseAddress(source, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return false;
    if (CVPixelBufferLockBaseAddress(destination, 0) != kCVReturnSuccess) {
        CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
        return false;
    }
    const uint8_t *from = CVPixelBufferGetBaseAddress(source);
    uint8_t *to = CVPixelBufferGetBaseAddress(destination);
    bool copied = from && to && MDPixelRowsFit(source, rowBytes, height) && MDPixelRowsFit(destination, rowBytes, height);
    if (copied) {
        size_t fromStride = CVPixelBufferGetBytesPerRow(source);
        size_t toStride = CVPixelBufferGetBytesPerRow(destination);
        for (size_t row = 0; row < height; row++) memcpy(to + row * toStride, from + row * fromStride, rowBytes);
    }
    CVPixelBufferUnlockBaseAddress(destination, 0);
    CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
    return copied;
}

static void MDPixelBufferProviderRelease(void *info, const void *data, size_t size) {
    (void)data;
    (void)size;
    CVPixelBufferUnlockBaseAddress((CVPixelBufferRef)info, kCVPixelBufferLock_ReadOnly);
    CVPixelBufferRelease((CVPixelBufferRef)info);
}

CGDataProviderRef MDPixelBufferCreateDataProvider(CVPixelBufferRef buffer, size_t count) {
    if (count == 0 || CVPixelBufferIsPlanar(buffer) || count > CVPixelBufferGetDataSize(buffer)) return NULL;
    if (CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return NULL;
    const void *bytes = CVPixelBufferGetBaseAddress(buffer);
    if (!bytes) {
        CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
        return NULL;
    }
    CGDataProviderRef provider = CGDataProviderCreateWithData((void *)CVPixelBufferRetain(buffer), bytes, count, MDPixelBufferProviderRelease);
    if (!provider) {
        CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
        CVPixelBufferRelease(buffer);
    }
    return provider;
}

typedef struct {
    size_t lower;
    size_t upper;
    float fraction;
} MDSample;

static MDSample MDSampleAt(float position, size_t limit) {
    long lower = (long)floorf(position);
    long last = (long)limit - 1;
    long clampedLower = lower < last ? lower : last;
    long upper = lower + 1 < last ? lower + 1 : last;
    MDSample sample;
    sample.lower = (size_t)(clampedLower > 0 ? clampedLower : 0);
    sample.upper = (size_t)(upper > 0 ? upper : 0);
    sample.fraction = position - (float)lower;
    return sample;
}

static uint8_t MDClampedByte(float value) {
    long rounded = (long)value;
    return (uint8_t)(rounded < 0 ? 0 : (rounded > 255 ? 255 : rounded));
}

static bool MDResampleYUVLocked(CVPixelBufferRef source, CVPixelBufferRef output, float shift, bool horizontalChroma, size_t maximumSurfaceBytes) {
    size_t width = CVPixelBufferGetWidth(output), height = CVPixelBufferGetHeight(output);
    size_t sourceWidth = CVPixelBufferGetWidth(source), sourceHeight = CVPixelBufferGetHeight(source);
    size_t chromaWidth = CVPixelBufferGetWidthOfPlane(source, 1), chromaHeight = CVPixelBufferGetHeightOfPlane(source, 1);
    const uint8_t *luma = CVPixelBufferGetBaseAddressOfPlane(source, 0);
    const uint8_t *chroma = CVPixelBufferGetBaseAddressOfPlane(source, 1);
    uint8_t *destination = CVPixelBufferGetBaseAddress(output);
    if (!luma || !chroma || !destination || width == 0 || height == 0 || sourceWidth == 0 || sourceHeight == 0 || chromaWidth == 0 || chromaHeight == 0) return false;
    if (CVPixelBufferGetPlaneCount(source) != 2 || CVPixelBufferIsPlanar(output)) return false;
    if (CVPixelBufferGetWidthOfPlane(source, 0) != sourceWidth || CVPixelBufferGetHeightOfPlane(source, 0) != sourceHeight || chromaWidth != (sourceWidth + 1) / 2 || chromaHeight != (sourceHeight + 1) / 2) return false;
    size_t lumaStride = CVPixelBufferGetBytesPerRowOfPlane(source, 0), chromaStride = CVPixelBufferGetBytesPerRowOfPlane(source, 1);
    size_t destinationStride = CVPixelBufferGetBytesPerRow(output);
    size_t chromaRowBytes, destinationRowBytes, columnBytes;
    if (__builtin_mul_overflow(chromaWidth, (size_t)2, &chromaRowBytes) || __builtin_mul_overflow(width, (size_t)4, &destinationRowBytes)
        || __builtin_mul_overflow(width, 2 * sizeof(MDSample), &columnBytes)) return false;
    if (lumaStride < sourceWidth || chromaStride < chromaRowBytes || destinationStride < destinationRowBytes
        || lumaStride > maximumSurfaceBytes / sourceHeight || chromaStride > maximumSurfaceBytes / chromaHeight
        || destinationStride > CVPixelBufferGetDataSize(output) / height) return false;
    MDSample *columns = malloc(columnBytes);
    if (!columns) return false;
    for (size_t column = 0; column < width; column++) {
        float position = ((float)column + 0.5f) * (float)sourceWidth / (float)width - 0.5f;
        columns[column * 2] = MDSampleAt(position, sourceWidth);
        columns[column * 2 + 1] = MDSampleAt(position / 2.0f - shift, chromaWidth);
    }
    for (size_t row = 0; row < height; row++) {
        float position = ((float)row + 0.5f) * (float)sourceHeight / (float)height - 0.5f;
        MDSample y = MDSampleAt(position, sourceHeight);
        MDSample uv = MDSampleAt(horizontalChroma ? floorf(position / 2.0f) : position / 2.0f - shift, chromaHeight);
        const uint8_t *yTop = luma + y.lower * lumaStride, *yBottom = luma + y.upper * lumaStride;
        const uint8_t *uvTop = chroma + uv.lower * chromaStride, *uvBottom = chroma + uv.upper * chromaStride;
        uint8_t *target = destination + row * destinationStride;
        for (size_t column = 0; column < width; column++) {
            MDSample x = columns[column * 2], cx = columns[column * 2 + 1];
            float top = (float)yTop[x.lower] * (1.0f - x.fraction) + (float)yTop[x.upper] * x.fraction;
            float bottom = (float)yBottom[x.lower] * (1.0f - x.fraction) + (float)yBottom[x.upper] * x.fraction;
            target[column * 4] = 255;
            target[column * 4 + 1] = MDClampedByte(top * (1.0f - y.fraction) + bottom * y.fraction + 0.5f);
            for (size_t component = 0; component < 2; component++) {
                float chromaTop = (float)uvTop[cx.lower * 2 + component] * (1.0f - cx.fraction) + (float)uvTop[cx.upper * 2 + component] * cx.fraction;
                float chromaBottom = (float)uvBottom[cx.lower * 2 + component] * (1.0f - cx.fraction) + (float)uvBottom[cx.upper * 2 + component] * cx.fraction;
                target[column * 4 + 2 + component] = MDClampedByte(chromaTop * (1.0f - uv.fraction) + chromaBottom * uv.fraction + 0.5f);
            }
        }
    }
    free(columns);
    return true;
}

bool MDPixelBufferResampleYUV(CVPixelBufferRef source, CVPixelBufferRef output, float shift, bool horizontalChroma, size_t maximumSurfaceBytes) {
    if (CVPixelBufferLockBaseAddress(source, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return false;
    if (CVPixelBufferLockBaseAddress(output, 0) != kCVReturnSuccess) {
        CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
        return false;
    }
    bool resampled = MDResampleYUVLocked(source, output, shift, horizontalChroma, maximumSurfaceBytes);
    CVPixelBufferUnlockBaseAddress(output, 0);
    CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
    return resampled;
}

static const OSType MDAlphaPlanarFormat = 0x76306138;
static vImage_YpCbCrToARGB MDWebMConversion;
static vImage_YpCbCrToARGB MDWebMFullRangeConversion;
static bool MDWebMConversionReady;
static bool MDWebMFullRangeConversionReady;
static pthread_once_t MDWebMConversionOnce = PTHREAD_ONCE_INIT;

static void MDGenerateWebMConversions(void) {
    vImage_YpCbCrPixelRange range = { 16, 128, 235, 240, 255, 0, 255, 0 };
    MDWebMConversionReady = vImageConvert_YpCbCrToARGB_GenerateConversion(kvImage_YpCbCrToARGBMatrix_ITU_R_601_4, &range, &MDWebMConversion, kvImage420Yp8_CbCr8, kvImageARGB8888, 0) == kvImageNoError;
    vImage_YpCbCrPixelRange fullRange = { 0, 128, 255, 255, 255, 0, 255, 0 };
    MDWebMFullRangeConversionReady = vImageConvert_YpCbCrToARGB_GenerateConversion(kvImage_YpCbCrToARGBMatrix_ITU_R_601_4, &fullRange, &MDWebMFullRangeConversion, kvImage420Yp8_CbCr8, kvImageARGB8888, 0) == kvImageNoError;
}

static bool MDConvertWebM(CVPixelBufferRef buffer, const vImage_Buffer *y, const vImage_Buffer *uv, const vImage_Buffer *converted, const vImage_YpCbCrToARGB *conversion, bool alpha, bool unpremultiply, size_t sourceWidth, size_t sourceHeight) {
    const uint8_t permutation[4] = {3, 2, 1, 0};
    if (vImageConvert_420Yp8_CbCr8ToARGB8888(y, uv, converted, conversion, permutation, 255, kvImageDoNotTile) != kvImageNoError) return false;
    if (!alpha) return true;
    void *alphaBytes = CVPixelBufferGetBaseAddressOfPlane(buffer, 2);
    if (CVPixelBufferGetWidthOfPlane(buffer, 2) != sourceWidth || CVPixelBufferGetHeightOfPlane(buffer, 2) != sourceHeight || CVPixelBufferGetBytesPerRowOfPlane(buffer, 2) < sourceWidth || !alphaBytes) return false;
    vImage_Buffer alphaPlane = { alphaBytes, sourceHeight, sourceWidth, CVPixelBufferGetBytesPerRowOfPlane(buffer, 2) };
    if (vImageOverwriteChannels_ARGB8888(&alphaPlane, converted, converted, 0x1, kvImageDoNotTile) != kvImageNoError) return false;
    vImage_Error status = unpremultiply ? vImageUnpremultiplyData_RGBA8888(converted, converted, kvImageDoNotTile) : vImagePremultiplyData_RGBA8888(converted, converted, kvImageDoNotTile);
    return status == kvImageNoError;
}

static bool MDRenderWebM(CVPixelBufferRef buffer, uint8_t *output, size_t width, size_t height, size_t bytesPerRow, bool unpremultiply, bool softwareVP9) {
    size_t sourceWidth = CVPixelBufferGetWidth(buffer);
    size_t sourceHeight = CVPixelBufferGetHeight(buffer);
    OSType format = CVPixelBufferGetPixelFormatType(buffer);
    bool alpha = format == MDAlphaPlanarFormat;
    bool packed = format == kCVPixelFormatType_32BGRA || (softwareVP9 && format == kCVPixelFormatType_32ARGB);
    if (!packed && format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange && format != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange && !alpha) return false;
    vImage_Buffer target = { output, height, width, bytesPerRow };
    if (packed) {
        void *bytes = CVPixelBufferGetBaseAddress(buffer);
        if (CVPixelBufferGetBytesPerRow(buffer) < sourceWidth * 4 || !bytes) return false;
        vImage_Buffer source = { bytes, sourceHeight, sourceWidth, CVPixelBufferGetBytesPerRow(buffer) };
        return vImageScale_ARGB8888(&source, &target, NULL, kvImageDoNotTile) == kvImageNoError;
    }
    pthread_once(&MDWebMConversionOnce, MDGenerateWebMConversions);
    bool fullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    const vImage_YpCbCrToARGB *conversion = fullRange ? (MDWebMFullRangeConversionReady ? &MDWebMFullRangeConversion : NULL) : (MDWebMConversionReady ? &MDWebMConversion : NULL);
    void *yBytes = CVPixelBufferGetPlaneCount(buffer) == (alpha ? 3 : 2) ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : NULL;
    void *uvBytes = yBytes ? CVPixelBufferGetBaseAddressOfPlane(buffer, 1) : NULL;
    if (!yBytes || !uvBytes
        || CVPixelBufferGetWidthOfPlane(buffer, 0) != sourceWidth || CVPixelBufferGetHeightOfPlane(buffer, 0) != sourceHeight
        || CVPixelBufferGetWidthOfPlane(buffer, 1) != (sourceWidth + 1) / 2 || CVPixelBufferGetHeightOfPlane(buffer, 1) != (sourceHeight + 1) / 2
        || CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) < sourceWidth || CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) < (sourceWidth + 1) / 2 * 2
        || !conversion) return false;
    vImage_Buffer y = { yBytes, sourceHeight, sourceWidth, CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) };
    vImage_Buffer uv = { uvBytes, (sourceHeight + 1) / 2, (sourceWidth + 1) / 2, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) };
    if (width == sourceWidth && height == sourceHeight) return MDConvertWebM(buffer, &y, &uv, &target, conversion, alpha, unpremultiply, sourceWidth, sourceHeight);
    size_t intermediateLength;
    if (__builtin_mul_overflow(sourceWidth * 4, sourceHeight, &intermediateLength)) return false;
    uint8_t *intermediate = calloc(intermediateLength, 1);
    if (!intermediate) return false;
    vImage_Buffer converted = { intermediate, sourceHeight, sourceWidth, sourceWidth * 4 };
    bool rendered = MDConvertWebM(buffer, &y, &uv, &converted, conversion, alpha, unpremultiply, sourceWidth, sourceHeight) && vImageScale_ARGB8888(&converted, &target, NULL, kvImageDoNotTile) == kvImageNoError;
    free(intermediate);
    return rendered;
}

CFDataRef MDPixelBufferCreateWebM(CVPixelBufferRef buffer, size_t width, size_t height, size_t bytesPerRow, bool unpremultiply, bool softwareVP9) {
    size_t minimumRow, length;
    if (width == 0 || height == 0 || __builtin_mul_overflow(width, (size_t)4, &minimumRow) || bytesPerRow < minimumRow || __builtin_mul_overflow(bytesPerRow, height, &length) || length > LONG_MAX) return NULL;
    if (CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return NULL;
    uint8_t *output = calloc(length, 1);
    bool rendered = output && MDRenderWebM(buffer, output, width, height, bytesPerRow, unpremultiply, softwareVP9);
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    if (!rendered) {
        free(output);
        return NULL;
    }
    return MDDataCreateTakingBytes(output, length);
}

CFDataRef MDFileCopyBytes(int descriptor, size_t count) {
    if (descriptor < 0 || count == 0 || count > LONG_MAX) return NULL;
    uint8_t *bytes = malloc(count);
    if (!bytes) return NULL;
    size_t offset = 0;
    while (offset < count) {
        ssize_t received = pread(descriptor, bytes + offset, count - offset, (off_t)offset);
        if (received < 0 && errno == EINTR) continue;
        if (received <= 0 || (size_t)received > count - offset) {
            free(bytes);
            return NULL;
        }
        offset += (size_t)received;
    }
    return MDDataCreateTakingBytes(bytes, count);
}

static _Thread_local _Atomic uint32_t *MDCurrentMarker;
static _Atomic(void *) MDWorkerMarker;
static pthread_key_t MDStackKey;
static pthread_once_t MDInstallOnce = PTHREAD_ONCE_INIT;
static bool MDStackKeyCreated;
static pthread_mutex_t MDInstallLock = PTHREAD_MUTEX_INITIALIZER;
static _Atomic bool MDInstalled;

static void MDFatalSignal(int number) {
    _Atomic uint32_t *marker = MDCurrentMarker;
    if (marker) atomic_store_explicit(marker, 2, memory_order_release);
    else {
        marker = atomic_load_explicit(&MDWorkerMarker, memory_order_acquire);
        if (marker) atomic_store_explicit(marker, 3, memory_order_release);
    }
    _exit(128 + number);
}

static void MDFreeStack(void *memory) {
    stack_t disabled = {0};
    disabled.ss_flags = SS_DISABLE;
    sigaltstack(&disabled, NULL);
    free(memory);
}

static void MDCreateStackKey(void) {
    MDStackKeyCreated = pthread_key_create(&MDStackKey, MDFreeStack) == 0;
}

bool MDCrashInstall(void) {
    pthread_once(&MDInstallOnce, MDCreateStackKey);
    if (!MDStackKeyCreated) return false;
    pthread_mutex_lock(&MDInstallLock);
    bool installed = true;
    const int signals[] = {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP, SIGSYS};
    struct sigaction action = {0};
    action.sa_handler = MDFatalSignal;
    action.sa_flags = SA_ONSTACK;
    sigemptyset(&action.sa_mask);
    for (size_t i = 0; i < sizeof(signals) / sizeof(signals[0]); i++) {
        struct sigaction current;
        if (sigaction(signals[i], NULL, &current) != 0 || current.sa_handler != MDFatalSignal || current.sa_flags != action.sa_flags) {
            if (sigaction(signals[i], &action, NULL) != 0) installed = false;
        }
    }
    atomic_store_explicit(&MDInstalled, installed, memory_order_release);
    pthread_mutex_unlock(&MDInstallLock);
    return installed;
}

static void *MDCrashEnterMarker(void *marker) {
    void *previous = MDCurrentMarker;
    if (MDInstalled && marker && !MDCrashInstall()) _exit(EXIT_FAILURE);
    if (MDInstalled && marker && !pthread_getspecific(MDStackKey)) {
        const size_t size = 128 * 1024;
        void *memory = malloc(size);
        if (memory) {
            stack_t stack = { .ss_sp = memory, .ss_size = size, .ss_flags = 0 };
            if (sigaltstack(&stack, NULL) == 0) pthread_setspecific(MDStackKey, memory);
            else free(memory);
        }
    }
    if (MDInstalled && marker) {
        sigset_t signals;
        sigemptyset(&signals);
        sigaddset(&signals, SIGSEGV);
        sigaddset(&signals, SIGBUS);
        sigaddset(&signals, SIGILL);
        sigaddset(&signals, SIGFPE);
        sigaddset(&signals, SIGABRT);
        sigaddset(&signals, SIGTRAP);
        sigaddset(&signals, SIGSYS);
        pthread_sigmask(SIG_UNBLOCK, &signals, NULL);
    }
    MDCurrentMarker = marker;
    return previous;
}

uintptr_t MDCrashEnter(IOSurfaceRef board, size_t offset) {
    return (uintptr_t)MDCrashEnterMarker(board ? BMWordAddress(board, offset) : NULL);
}

void MDCrashLeave(uintptr_t previous) {
    MDCurrentMarker = (_Atomic uint32_t *)previous;
}

