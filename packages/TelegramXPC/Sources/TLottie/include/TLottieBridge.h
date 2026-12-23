#import <Foundation/Foundation.h>
#import <IOSurface/IOSurfaceRef.h>

NS_ASSUME_NONNULL_BEGIN

@interface TLottieBridge : NSObject
- (instancetype _Nullable)initWithJson:(NSString *)json;
- (void)renderFrameWithIndex:(int32_t)index into:(uint8_t *)buffer width:(int32_t)width height:(int32_t)height bytesPerRow:(int32_t)bytesPerRow;
- (BOOL)renderFrameIfPossibleWithIndex:(int32_t)index into:(uint8_t *)buffer width:(int32_t)width height:(int32_t)height bytesPerRow:(int32_t)bytesPerRow;
- (BOOL)renderFrameWithIndex:(int32_t)index intoSurface:(IOSurfaceRef)surface offset:(size_t)offset width:(int32_t)width height:(int32_t)height bytesPerRow:(int32_t)bytesPerRow NS_SWIFT_NAME(renderFrame(index:surface:offset:width:height:bytesPerRow:));
- (NSData * _Nullable)frameDataWithIndex:(int32_t)index width:(int32_t)width height:(int32_t)height bytesPerRow:(int32_t)bytesPerRow NS_SWIFT_NAME(frameData(index:width:height:bytesPerRow:));
- (int32_t)startFrame;
- (int32_t)endFrame;
- (int32_t)fps;
- (void)setColorWithRed:(double)red green:(double)green blue:(double)blue forKeyPath:(NSString *)keyPath NS_SWIFT_NAME(setColor(red:green:blue:forKeyPath:));
@end

NS_ASSUME_NONNULL_END
