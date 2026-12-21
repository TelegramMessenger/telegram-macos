#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

@interface TGGifConverterFrame : NSObject
@property (nonatomic, readonly) CGImageRef image;
@property (nonatomic, readonly) NSTimeInterval duration;
- (instancetype)initWithImage:(CGImageRef)image duration:(NSTimeInterval)duration;
@end

@interface TGGifConverter : NSObject
+ (void)convertFramesWithCount:(NSUInteger)frameCount size:(CGSize)size exportPath:(NSString *)exportPath frameProvider:(TGGifConverterFrame * _Nullable (^)(NSUInteger index))frameProvider completionHandler:(void (^)(NSString *path))completionHandler errorHandler:(dispatch_block_t)errorHandler cancelHandler:(BOOL (^)(void))cancelHandler NS_SWIFT_NAME(convertFrames(count:size:exportPath:frameProvider:completionHandler:errorHandler:cancelHandler:));
@end

NS_ASSUME_NONNULL_END
