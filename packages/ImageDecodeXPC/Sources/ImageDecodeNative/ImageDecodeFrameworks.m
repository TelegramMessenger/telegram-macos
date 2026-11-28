#import "ImageDecodeNative.h"
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import <execinfo.h>
#import <stdatomic.h>
#import <pthread.h>

typedef struct ImageDecodeFrameworkEntry {
    const struct mach_header *header;
    char *path;
    struct ImageDecodeFrameworkEntry *next;
} ImageDecodeFrameworkEntry;

static pthread_mutex_t ImageDecodeFrameworkLock = PTHREAD_MUTEX_INITIALIZER;
static ImageDecodeFrameworkEntry *ImageDecodeFrameworks = NULL;
static _Atomic bool ImageDecodeTraceAppKit = false;
static void *ImageDecodeAppKitFrames[80];
static _Atomic int ImageDecodeAppKitFrameCount = 0;

static void ImageDecodeImageAdded(const struct mach_header *header, intptr_t slide) {
    Dl_info info = {0};
    if (!dladdr(header, &info) || info.dli_fname == NULL || strstr(info.dli_fname, ".framework/") == NULL) return;
    if (atomic_load(&ImageDecodeTraceAppKit) && strstr(info.dli_fname, "/AppKit.framework/") != NULL) {
        int expected = 0;
        if (atomic_compare_exchange_strong(&ImageDecodeAppKitFrameCount, &expected, -1)) {
            int count = backtrace(ImageDecodeAppKitFrames, sizeof(ImageDecodeAppKitFrames) / sizeof(ImageDecodeAppKitFrames[0]));
            atomic_store(&ImageDecodeAppKitFrameCount, count);
        }
    }
    ImageDecodeFrameworkEntry *entry = malloc(sizeof(ImageDecodeFrameworkEntry));
    if (entry == NULL) abort();
    entry->header = header;
    entry->path = strdup(info.dli_fname);
    if (entry->path == NULL) abort();
    pthread_mutex_lock(&ImageDecodeFrameworkLock);
    entry->next = ImageDecodeFrameworks;
    ImageDecodeFrameworks = entry;
    pthread_mutex_unlock(&ImageDecodeFrameworkLock);
}

static void ImageDecodeImageRemoved(const struct mach_header *header, intptr_t slide) {
    pthread_mutex_lock(&ImageDecodeFrameworkLock);
    ImageDecodeFrameworkEntry **previous = &ImageDecodeFrameworks;
    while (*previous != NULL) {
        ImageDecodeFrameworkEntry *entry = *previous;
        if (entry->header == header) {
            *previous = entry->next;
            free(entry->path);
            free(entry);
            break;
        }
        previous = &entry->next;
    }
    pthread_mutex_unlock(&ImageDecodeFrameworkLock);
}

static void ImageDecodeTrackFrameworks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        _dyld_register_func_for_remove_image(ImageDecodeImageRemoved);
        _dyld_register_func_for_add_image(ImageDecodeImageAdded);
    });
}

void ImageDecodeTraceFrameworkLoads(void) {
    atomic_store(&ImageDecodeTraceAppKit, true);
    ImageDecodeTrackFrameworks();
}

NSArray<NSString *> *ImageDecodeLoadedFrameworks(void) {
    ImageDecodeTrackFrameworks();
    pthread_mutex_lock(&ImageDecodeFrameworkLock);
    NSUInteger count = 0;
    for (ImageDecodeFrameworkEntry *entry = ImageDecodeFrameworks; entry != NULL; entry = entry->next) count++;
    char **snapshot = count == 0 ? NULL : malloc(count * sizeof(char *));
    if (count != 0 && snapshot == NULL) abort();
    NSUInteger index = 0;
    for (ImageDecodeFrameworkEntry *entry = ImageDecodeFrameworks; entry != NULL; entry = entry->next) {
        snapshot[index] = strdup(entry->path);
        if (snapshot[index] == NULL) abort();
        index++;
    }
    pthread_mutex_unlock(&ImageDecodeFrameworkLock);
    NSMutableArray<NSString *> *paths = [[NSMutableArray alloc] initWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        NSString *value = [NSString stringWithUTF8String:snapshot[i]];
        if (value != nil) [paths addObject:value];
        free(snapshot[i]);
    }
    free(snapshot);
    return paths;
}

NSArray<NSString *> *ImageDecodeAppKitLoadBacktrace(void) {
    int count = atomic_load(&ImageDecodeAppKitFrameCount);
    if (count <= 0) return @[];
    char **symbols = backtrace_symbols(ImageDecodeAppKitFrames, count);
    if (symbols == NULL) return @[];
    NSMutableArray<NSString *> *frames = [[NSMutableArray alloc] initWithCapacity:count];
    for (int i = 0; i < count; i++) {
        NSString *value = [NSString stringWithUTF8String:symbols[i]];
        if (value != nil) [frames addObject:value];
    }
    free(symbols);
    return frames;
}
