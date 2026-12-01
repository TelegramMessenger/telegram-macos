#import <Foundation/Foundation.h>
#import "Sessions.h"

@interface TelegramAppcastFactory : NSObject
+ (void)configureUpdater:(id)updater identifier:(NSString *)identifier;
+ (void)setRelaunch:(BOOL)relaunch forUpdater:(id)updater;
@end

int main(void) {
    @autoreleasepool {
        NSObject *ready = [NSObject new];
        NSObject *staged = [NSObject new];
        NSString *host = @"org.telegram.session-test";
        [TelegramAppcastFactory configureUpdater:ready identifier:host];
        [TelegramAppcastFactory configureUpdater:staged identifier:host];
        NSString *original = TGInstallationIdentifier(ready, host);
        NSString *candidate = TGInstallationIdentifier(staged, host);
        if ([original isEqualToString:candidate] || ![TGOriginalBundleIdentifier(original) isEqualToString:host] || ![TGOriginalBundleIdentifier(candidate) isEqualToString:host]) { return 1; }
        [TelegramAppcastFactory configureUpdater:ready identifier:host];
        if ([original isEqualToString:TGInstallationIdentifier(ready, host)]) { return 2; }
        [TelegramAppcastFactory setRelaunch:NO forUpdater:ready];
        if (TGInstallationRelaunch(ready, YES) || !TGInstallationRelaunch(staged, YES)) { return 3; }
        NSString *invalid = @"org.telegram.session-test.telegram-update.invalid";
        if (![TGOriginalBundleIdentifier(invalid) isEqualToString:invalid]) { return 4; }
    }
    return 0;
}
