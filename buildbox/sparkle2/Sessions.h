#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static inline NSString *TGInstallationIdentifier(id owner, NSString *fallback) {
    return objc_getAssociatedObject(owner, @selector(telegramInstallationIdentifier)) ?: fallback;
}

static inline void TGSetInstallationIdentifier(id owner, NSString *identifier) {
    objc_setAssociatedObject(owner, @selector(telegramInstallationIdentifier), identifier, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static inline NSString *TGOriginalBundleIdentifier(NSString *identifier) {
    NSRange marker = [identifier rangeOfString:@".telegram-update." options:NSBackwardsSearch];
    if (marker.location != NSNotFound && [[NSUUID alloc] initWithUUIDString:[identifier substringFromIndex:NSMaxRange(marker)]] != nil) {
        return [identifier substringToIndex:marker.location];
    }
    return identifier;
}

static inline BOOL TGInstallationRelaunch(id owner, BOOL fallback) {
    NSNumber *choice = objc_getAssociatedObject(owner, @selector(telegramInstallationRelaunch));
    return choice == nil ? fallback : choice.boolValue;
}
