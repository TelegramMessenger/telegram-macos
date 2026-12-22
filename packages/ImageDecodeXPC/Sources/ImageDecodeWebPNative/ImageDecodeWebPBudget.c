#include "ImageDecodeWebPBudget.h"
#include "ImageDecodeWebPThreads.h"
#include "encode.h"
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

struct ImageDecodeWebPBudget {
    pthread_mutex_t lock;
    atomic_size_t references;
    size_t limit;
    size_t bytes;
    size_t peak;
    bool exceeded;
    bool invalidFree;
};

typedef struct ImageDecodeWebPAllocation {
    ImageDecodeWebPBudget *budget;
    size_t bytes;
    struct ImageDecodeWebPAllocation *previous;
    struct ImageDecodeWebPAllocation *next;
} ImageDecodeWebPAllocation;

_Static_assert(sizeof(ImageDecodeWebPAllocation) % 16 == 0, "allocation header must keep user pointers 16-byte aligned");

#define ImageDecodeWebPChargedHeaderSize ((size_t)16)
#define ImageDecodeWebPRegistryBucketBits 12
#define ImageDecodeWebPRegistryBucketCount ((size_t)1 << ImageDecodeWebPRegistryBucketBits)

static pthread_mutex_t ImageDecodeWebPRegistryLock = PTHREAD_MUTEX_INITIALIZER;
static ImageDecodeWebPAllocation *ImageDecodeWebPRegistryBuckets[ImageDecodeWebPRegistryBucketCount];

static _Thread_local ImageDecodeWebPBudget *ImageDecodeWebPCurrentBudget;

ImageDecodeWebPBudget *ImageDecodeWebPBudgetCreate(size_t limit) {
    if (limit < sizeof(ImageDecodeWebPBudget)) return NULL;
    ImageDecodeWebPBudget *budget = calloc(1, sizeof(*budget));
    if (budget == NULL) return NULL;
    pthread_mutex_init(&budget->lock, NULL);
    atomic_init(&budget->references, 1);
    budget->limit = limit;
    budget->bytes = sizeof(*budget);
    budget->peak = sizeof(*budget);
    return budget;
}

void ImageDecodeWebPBudgetRelease(ImageDecodeWebPBudget *budget) {
    if (budget != NULL && atomic_fetch_sub(&budget->references, 1) == 1) {
        pthread_mutex_destroy(&budget->lock);
        free(budget);
    }
}

ImageDecodeWebPBudget *ImageDecodeWebPBudgetBegin(ImageDecodeWebPBudget *budget, size_t limit) {
    ImageDecodeWebPBudget *previous = ImageDecodeWebPCurrentBudget;
    pthread_mutex_lock(&budget->lock);
    budget->limit = limit;
    pthread_mutex_unlock(&budget->lock);
    ImageDecodeWebPCurrentBudget = budget;
    return previous;
}

void ImageDecodeWebPBudgetEnd(ImageDecodeWebPBudget *previous) {
    ImageDecodeWebPCurrentBudget = previous;
}

size_t ImageDecodeWebPBudgetBytes(ImageDecodeWebPBudget *budget) {
    pthread_mutex_lock(&budget->lock);
    size_t value = budget->bytes;
    pthread_mutex_unlock(&budget->lock);
    return value;
}

size_t ImageDecodeWebPBudgetPeak(ImageDecodeWebPBudget *budget) {
    pthread_mutex_lock(&budget->lock);
    size_t value = budget->peak;
    pthread_mutex_unlock(&budget->lock);
    return value;
}

size_t ImageDecodeWebPBudgetLimit(ImageDecodeWebPBudget *budget) {
    pthread_mutex_lock(&budget->lock);
    size_t value = budget->limit;
    pthread_mutex_unlock(&budget->lock);
    return value;
}

bool ImageDecodeWebPBudgetExceeded(ImageDecodeWebPBudget *budget) {
    pthread_mutex_lock(&budget->lock);
    bool value = budget->exceeded;
    pthread_mutex_unlock(&budget->lock);
    return value;
}

bool ImageDecodeWebPBudgetInvalidFree(ImageDecodeWebPBudget *budget) {
    pthread_mutex_lock(&budget->lock);
    bool value = budget->invalidFree;
    pthread_mutex_unlock(&budget->lock);
    return value;
}

static void ImageDecodeWebPMarkInvalidFree(ImageDecodeWebPBudget *budget) {
    if (budget == NULL) return;
    pthread_mutex_lock(&budget->lock);
    budget->exceeded = true;
    budget->invalidFree = true;
    pthread_mutex_unlock(&budget->lock);
}

static void ImageDecodeWebPMarkExceeded(ImageDecodeWebPBudget *budget) {
    if (budget == NULL) return;
    pthread_mutex_lock(&budget->lock);
    budget->exceeded = true;
    pthread_mutex_unlock(&budget->lock);
}

static size_t ImageDecodeWebPRegistryBucketIndex(const void *userPointer) {
    uint64_t address = (uint64_t)(uintptr_t)userPointer;
    return (size_t)((address * 0x9E3779B97F4A7C15ULL) >> (64 - ImageDecodeWebPRegistryBucketBits));
}

static void ImageDecodeWebPRegistryInsert(ImageDecodeWebPAllocation *allocation) {
    size_t index = ImageDecodeWebPRegistryBucketIndex(allocation + 1);
    pthread_mutex_lock(&ImageDecodeWebPRegistryLock);
    allocation->previous = NULL;
    allocation->next = ImageDecodeWebPRegistryBuckets[index];
    if (allocation->next != NULL) allocation->next->previous = allocation;
    ImageDecodeWebPRegistryBuckets[index] = allocation;
    pthread_mutex_unlock(&ImageDecodeWebPRegistryLock);
}

static ImageDecodeWebPAllocation *ImageDecodeWebPRegistryRemove(void *userPointer) {
    size_t index = ImageDecodeWebPRegistryBucketIndex(userPointer);
    pthread_mutex_lock(&ImageDecodeWebPRegistryLock);
    ImageDecodeWebPAllocation *allocation = ImageDecodeWebPRegistryBuckets[index];
    while (allocation != NULL && (void *)(allocation + 1) != userPointer) allocation = allocation->next;
    if (allocation != NULL) {
        if (allocation->previous != NULL) allocation->previous->next = allocation->next;
        else ImageDecodeWebPRegistryBuckets[index] = allocation->next;
        if (allocation->next != NULL) allocation->next->previous = allocation->previous;
    }
    pthread_mutex_unlock(&ImageDecodeWebPRegistryLock);
    return allocation;
}

static void *ImageDecodeWebPAllocate(uint64_t count, size_t size, bool zeroed) {
    ImageDecodeWebPBudget *budget = ImageDecodeWebPCurrentBudget;
    if (size != 0 && (count > (SIZE_MAX - sizeof(ImageDecodeWebPAllocation)) / size || count > (1ULL << 34) / size)) {
        ImageDecodeWebPMarkExceeded(budget);
        return NULL;
    }
    size_t payloadBytes = (size_t)count * size;
    size_t bytes = payloadBytes + ImageDecodeWebPChargedHeaderSize;
    if (budget != NULL) {
        pthread_mutex_lock(&budget->lock);
        if (budget->bytes > budget->limit || bytes > budget->limit - budget->bytes) {
            budget->exceeded = true;
            pthread_mutex_unlock(&budget->lock);
            return NULL;
        }
        budget->bytes += bytes;
        if (budget->bytes > budget->peak) budget->peak = budget->bytes;
        atomic_fetch_add(&budget->references, 1);
        pthread_mutex_unlock(&budget->lock);
    }
    size_t allocatedBytes = payloadBytes + sizeof(ImageDecodeWebPAllocation);
    ImageDecodeWebPAllocation *allocation = zeroed ? calloc(1, allocatedBytes) : malloc(allocatedBytes);
    if (allocation == NULL) {
        if (budget != NULL) {
            pthread_mutex_lock(&budget->lock);
            budget->bytes -= bytes;
            pthread_mutex_unlock(&budget->lock);
            ImageDecodeWebPBudgetRelease(budget);
        }
        return NULL;
    }
    allocation->budget = budget;
    allocation->bytes = bytes;
    ImageDecodeWebPRegistryInsert(allocation);
    return allocation + 1;
}

void *WebPSafeMalloc(uint64_t count, size_t size) {
    return ImageDecodeWebPAllocate(count, size, false);
}

void *WebPSafeCalloc(uint64_t count, size_t size) {
    return ImageDecodeWebPAllocate(count, size, true);
}

void WebPSafeFree(void *pointer) {
    if (pointer == NULL) return;
    ImageDecodeWebPAllocation *allocation = ImageDecodeWebPRegistryRemove(pointer);
    if (allocation == NULL) {
        ImageDecodeWebPMarkInvalidFree(ImageDecodeWebPCurrentBudget);
        return;
    }
    ImageDecodeWebPBudget *budget = allocation->budget;
    if (budget != NULL) {
        pthread_mutex_lock(&budget->lock);
        budget->bytes -= allocation->bytes;
        pthread_mutex_unlock(&budget->lock);
    }
    free(allocation);
    ImageDecodeWebPBudgetRelease(budget);
}

void *WebPMalloc(size_t size) {
    return WebPSafeMalloc(1, size);
}

void WebPFree(void *pointer) {
    WebPSafeFree(pointer);
}

void WebPCopyPlane(const uint8_t *source, int sourceStride, uint8_t *destination, int destinationStride, int width, int height) {
    for (int row = 0; row < height; row++) {
        memcpy(destination, source, (size_t)width);
        source += sourceStride;
        destination += destinationStride;
    }
}

void WebPCopyPixels(const WebPPicture *source, WebPPicture *destination) {
    WebPCopyPlane((const uint8_t *)source->argb, source->argb_stride * 4, (uint8_t *)destination->argb, destination->argb_stride * 4, source->width * 4, source->height);
}

extern int GetColorPalette(const WebPPicture *picture, uint32_t *palette);

int WebPGetColorPalette(const WebPPicture *picture, uint32_t *palette) {
    return GetColorPalette(picture, palette);
}
