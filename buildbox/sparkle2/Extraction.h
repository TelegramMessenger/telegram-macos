#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TelegramUpdateExtraction : NSObject
+ (nullable NSString *)extractArchive:(NSString *)archive into:(NSString *)destination host:(NSString *)host signature:(NSString *)signature;
+ (nullable NSString *)verifyApp:(NSString *)app host:(NSString *)host;
@end

NS_ASSUME_NONNULL_END
