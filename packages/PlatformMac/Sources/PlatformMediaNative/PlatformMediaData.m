#import <Foundation/Foundation.h>
#include "PlatformMediaNative.h"

CFDataRef PMNDataCreateTakingBytes(void *bytes, size_t count) {
    if (!bytes) return NULL;
    if (count == 0 || count > LONG_MAX) {
        free(bytes);
        return NULL;
    }
    NSData *data = [[NSData alloc] initWithBytesNoCopy:bytes length:count freeWhenDone:YES];
    if (!data) free(bytes);
    return (__bridge_retained CFDataRef)data;
}
