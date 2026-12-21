#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

@interface ObjcUtils : NSObject
+ (NSArray *)textCheckingResultsForText:(NSString *)text highlightMentions:(bool)highlightMentions highlightTags:(bool)highlightTags highlightCommands:(bool)highlightCommands dotInMention:(bool)dotInMention;
+(NSArray<NSView *> *__nonnull)findElementsByClass:(NSString *__nonnull)className inView:(NSView *__nonnull)view;
+(NSString * __nonnull)callEmojies:(NSData *__nonnull)keySha256;
+ (NSString * __nullable)_youtubeVideoIdFromText:(NSString * __nullable)text originalUrl:(NSString * __nullable)originalUrl startTime:(NSTimeInterval *)startTime;
@end

NSArray<NSString *> *  __nonnull cut_long_message(NSString *message, int max_length);
int64_t SystemIdleTime(void);
NSDictionary<NSString *, NSString *> * __nonnull audioTags(AVURLAsset *asset);

BOOL isEnterAccessObjc(NSEvent *theEvent, BOOL byCmdEnter);

NSArray<NSString *> * __nonnull currentAppInputSource();
NSString * __nonnull currentKeyboardLanguage();
double mappingRange(double x, double in_min, double in_max, double out_min, double out_max);

CMTimebaseRef _Nullable createTimebase(void);
CMTimebaseRef _Nullable createTimebaseWithClock(CMClockRef clock);

BOOL setWindowCaptureExclusion(NSWindow * _Nonnull window, CGRect rect, BOOL exclude);

void TGDisableLayerActions(CALayer * _Nonnull layer);

#import "DateUtils.h"
#import "GZip.h"
#import "FastBlur.h"
#import "CalendarUtils.h"
#import "TGCurrencyFormatter.h"
#import "EDSunriseSet.h"
