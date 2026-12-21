#ifndef IMAGE_DECODE_TRANSPORT_NATIVE_H
#define IMAGE_DECODE_TRANSPORT_NATIVE_H
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOSurface/IOSurfaceRef.h>

NS_ASSUME_NONNULL_BEGIN

NSData *_Nullable ImageDecodeSurfaceCreateReadOnlyBytes(IOSurfaceRef surface, size_t count);
uintptr_t ImageDecodeDataStorageIdentity(NSData *data);

NS_ASSUME_NONNULL_END
#endif
