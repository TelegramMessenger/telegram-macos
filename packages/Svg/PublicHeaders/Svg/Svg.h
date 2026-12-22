#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

void SvgSetWorkingMemoryLimit(NSUInteger bytes);
bool SvgWorkingMemoryLimitExceeded(void);

NSDictionary * _Nullable svgSlotsDataFromSVG(NSData * _Nonnull data, CGSize imageSize);
NSData * _Nullable prepareSvgImage(NSData * _Nonnull data);
CGImageRef _Nullable createSvgImageNano(NSData * _Nonnull data, CGSize size, NSArray<NSDictionary *> * _Nullable slotItems) CF_RETURNS_RETAINED;
CGImageRef _Nullable createSvgImageNanoAtScale(NSData * _Nonnull data, CGSize size, NSArray<NSDictionary *> * _Nullable slotItems, CGFloat canvasScale) CF_RETURNS_RETAINED;
CGImageRef _Nullable createPreparedSvgImage(NSData * _Nonnull data, CGSize size, CGColorRef _Nullable backgroundColor, CGFloat scale) CF_RETURNS_RETAINED;
CGImageRef _Nullable createSvgImage(NSData * _Nonnull data, CGSize size, CGColorRef _Nullable backgroundColor, CGColorRef _Nullable foregroundColor, CGFloat scale, bool opaque) CF_RETURNS_RETAINED;
