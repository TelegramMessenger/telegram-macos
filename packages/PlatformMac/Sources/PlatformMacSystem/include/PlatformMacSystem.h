#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MacSystem : NSObject
+ (NSString *)deviceModelName;
+ (NSArray<NSString *> *)keyboardLanguages;
+ (NSArray<NSString *> *)typingLanguages;
+ (nullable NSString *)keyboardLanguage;
+ (NSTimeInterval)idleTime;
+ (BOOL)setCaptureExclusion:(CGRect)rect windowNumber:(NSInteger)windowNumber;
@end

@interface MacPreviewTransition : NSObject
- (nullable id)transitionImage;
@end

NS_ASSUME_NONNULL_END
