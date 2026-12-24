#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

//! Project version number for libwebp.
FOUNDATION_EXPORT double libwebpVersionNumber;

//! Project version string for libwebp.
FOUNDATION_EXPORT const unsigned char libwebpVersionString[];

// In this header, you should import all the public headers of your framework using statements like #import <libwebp/PublicHeader.h>

NSData * _Nullable convertToWebP(CGImageRef _Nonnull image, CGFloat quality);

