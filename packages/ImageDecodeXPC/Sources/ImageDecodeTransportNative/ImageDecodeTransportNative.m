#import "ImageDecodeTransportNative.h"
#include <IOKit/IOReturn.h>
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdlib.h>
#include <unistd.h>

static dispatch_queue_t ImageDecodeSurfaceReleaseQueue(void) {
    static dispatch_once_t once;
    static dispatch_queue_t queue;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("org.telegram.ImageDecode.surfaceRelease", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    });
    return queue;
}

static void ImageDecodeSurfaceUnlockAndRelease(void *context) {
    IOSurfaceRef surface = context;
    IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL);
    CFRelease(surface);
}

NSData *ImageDecodeSurfaceCreateReadOnlyBytes(IOSurfaceRef surface, size_t count) {
    if (count == 0 || count > LONG_MAX || count > IOSurfaceGetAllocSize(surface)) return nil;
    if (IOSurfaceLock(surface, kIOSurfaceLockReadOnly, NULL) != kIOReturnSuccess) return nil;
    void *bytes = IOSurfaceGetBaseAddress(surface);
    if (!bytes) {
        IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL);
        return nil;
    }
    void *owner = (void *)CFRetain(surface);
    NSData *data = [[NSData alloc] initWithBytesNoCopy:bytes length:count deallocator:^(void *pointer, NSUInteger length) {
        if (pthread_main_np()) {
            dispatch_async_f(ImageDecodeSurfaceReleaseQueue(), owner, ImageDecodeSurfaceUnlockAndRelease);
        } else {
            ImageDecodeSurfaceUnlockAndRelease(owner);
        }
    }];
    if (!data) ImageDecodeSurfaceUnlockAndRelease(owner);
    return data;
}

uintptr_t ImageDecodeDataStorageIdentity(NSData *data) {
    return (uintptr_t)data.bytes;
}
