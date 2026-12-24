#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

@class CALayer;

NS_ASSUME_NONNULL_BEGIN

@interface MacSystem : NSObject
+ (NSString *)deviceModelName;
+ (NSArray<NSString *> *)keyboardLanguages;
+ (NSArray<NSString *> *)typingLanguages;
+ (nullable NSString *)keyboardLanguage;
+ (nullable NSObject *)layerFilter:(NSString *)type;
+ (nullable CALayer *)backdropLayer;
+ (NSTimeInterval)idleTime;
+ (BOOL)setCaptureExclusion:(CGRect)rect windowNumber:(NSInteger)windowNumber;
@end

@interface MacPreviewTransition : NSObject
- (nullable id)transitionImage;
@end

NS_ASSUME_NONNULL_END
