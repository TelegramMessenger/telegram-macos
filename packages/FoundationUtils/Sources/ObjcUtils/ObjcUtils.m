#import "ObjcUtils.h"
#import <dlfcn.h>

typedef OSStatus (*CMTimebaseCreateFn)(CFAllocatorRef, CMClockRef, CMTimebaseRef *);

static CMTimebaseCreateFn getCreateTimebaseFunc(void) {
    static CMTimebaseCreateFn cachedFunc = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cachedFunc = (CMTimebaseCreateFn)dlsym(RTLD_DEFAULT, "CMTimebaseCreateWithSourceClock");
        if (cachedFunc == NULL) {
            cachedFunc = (CMTimebaseCreateFn)dlsym(RTLD_DEFAULT, "CMTimebaseCreateWithMasterClock");
        }
    });
    return cachedFunc;
}

CMTimebaseRef createTimebaseWithClock(CMClockRef clock) {
    CMTimebaseRef timebase = NULL;
    CMTimebaseCreateFn createFunc = getCreateTimebaseFunc();
    if (createFunc != NULL) {
        createFunc(kCFAllocatorDefault, clock, &timebase);
    }
    return timebase;
}

CMTimebaseRef createTimebase(void) {
    return createTimebaseWithClock(CMClockGetHostTimeClock());
}
