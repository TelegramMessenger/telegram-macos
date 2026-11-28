#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

void ImageDecodeTraceFrameworkLoads(void);
NSArray<NSString *> *ImageDecodeLoadedFrameworks(void);
NSArray<NSString *> *ImageDecodeAppKitLoadBacktrace(void);

@interface ImageDecodeWebP : NSObject
@property (nonatomic, readonly) NSUInteger width;
@property (nonatomic, readonly) NSUInteger height;
@property (nonatomic, readonly) NSUInteger frameCount;
@property (nonatomic, readonly) NSUInteger decodedFrameCount;
@property (nonatomic, readonly) NSUInteger nativeAllocationBytes;
@property (nonatomic, readonly) NSUInteger nativeAllocationPeak;
@property (nonatomic, readonly) NSUInteger nativeAllocationLimit;
@property (nonatomic, readonly) BOOL nativeAllocationLimitExceeded;
- (nullable instancetype)initWithData:(NSData *)data;
- (NSTimeInterval)frameDurationAtIndex:(NSUInteger)index;
- (nullable CGImageRef)createFrameAtIndex:(NSUInteger)index CF_RETURNS_RETAINED;
@end

NS_ASSUME_NONNULL_END
