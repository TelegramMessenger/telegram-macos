#include "ImageDecodeWebPBudget.h"
#include "encode.h"
#include <pthread.h>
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
};

typedef union {
    struct {
        ImageDecodeWebPBudget *budget;
        size_t bytes;
    } allocation;
    max_align_t alignment;
} ImageDecodeWebPAllocation;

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

static void *ImageDecodeWebPAllocate(uint64_t count, size_t size, bool zeroed) {
    ImageDecodeWebPBudget *budget = ImageDecodeWebPCurrentBudget;
    if (size != 0 && (count > (SIZE_MAX - sizeof(ImageDecodeWebPAllocation)) / size || count > (1ULL << 34) / size)) {
        if (budget != NULL) {
            pthread_mutex_lock(&budget->lock);
            budget->exceeded = true;
            pthread_mutex_unlock(&budget->lock);
        }
        return NULL;
    }
    size_t bytes = (size_t)count * size + sizeof(ImageDecodeWebPAllocation);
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
    ImageDecodeWebPAllocation *allocation = zeroed ? calloc(1, bytes) : malloc(bytes);
    if (allocation == NULL) {
        if (budget != NULL) {
            pthread_mutex_lock(&budget->lock);
            budget->bytes -= bytes;
            pthread_mutex_unlock(&budget->lock);
            ImageDecodeWebPBudgetRelease(budget);
        }
        return NULL;
    }
    allocation->allocation.budget = budget;
    allocation->allocation.bytes = bytes;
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
    ImageDecodeWebPAllocation *allocation = (ImageDecodeWebPAllocation *)pointer - 1;
    ImageDecodeWebPBudget *budget = allocation->allocation.budget;
    if (budget != NULL) {
        pthread_mutex_lock(&budget->lock);
        budget->bytes -= allocation->allocation.bytes;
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
