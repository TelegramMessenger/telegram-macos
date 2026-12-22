#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

@interface ObjcUtils : NSObject
+(NSString * __nonnull)callEmojies:(NSData *__nonnull)keySha256;
+ (NSString * __nullable)_youtubeVideoIdFromText:(NSString * __nullable)text originalUrl:(NSString * __nullable)originalUrl startTime:(NSTimeInterval *)startTime;
@end

NSArray<NSString *> *  __nonnull cut_long_message(NSString *message, int max_length);
NSDictionary<NSString *, NSString *> * __nonnull audioTags(AVURLAsset *asset);

double mappingRange(double x, double in_min, double in_max, double out_min, double out_max);

CMTimebaseRef _Nullable createTimebase(void);
CMTimebaseRef _Nullable createTimebaseWithClock(CMClockRef clock);

#import "DateUtils.h"
#import "GZip.h"
#import "FastBlur.h"
#import "CalendarUtils.h"
#import "TGCurrencyFormatter.h"
#import "EDSunriseSet.h"
