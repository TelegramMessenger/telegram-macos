#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

CMTimebaseRef _Nullable createTimebase(void);
CMTimebaseRef _Nullable createTimebaseWithClock(CMClockRef _Nonnull clock);
