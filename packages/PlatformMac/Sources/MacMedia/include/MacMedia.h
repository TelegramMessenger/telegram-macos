#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

NSDictionary<NSString *, NSString *> * __nonnull audioTags(AVURLAsset *asset);
CMTimebaseRef _Nullable createTimebase(void);
CMTimebaseRef _Nullable createTimebaseWithClock(CMClockRef clock);
