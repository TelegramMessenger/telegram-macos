#import "ImageDecodeTransportNative.h"

uintptr_t ImageDecodeDataStorageIdentity(NSData *data) {
    return (uintptr_t)data.bytes;
}
