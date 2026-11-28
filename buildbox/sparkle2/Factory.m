#import <Foundation/Foundation.h>
#import "SUAppcast+Private.h"
#import "Sessions.h"
#import "SUAppcastItem+Private.h"
#import "SPUAppcastItemStateResolver.h"
#import "SUStandardVersionComparator.h"

__attribute__((visibility("default")))
@interface TelegramAppcastFactory : NSObject
+ (SUAppcast *)appcastWithData:(NSData *)data hostVersion:(NSString *)version;
+ (SUAppcastItem *)itemWithProperties:(NSDictionary *)properties hostVersion:(NSString *)version;
+ (void)configureUpdater:(id)updater identifier:(NSString *)identifier;
+ (void)setRelaunch:(BOOL)relaunch forUpdater:(id)updater;
@end

@implementation TelegramAppcastFactory
+ (void)configureUpdater:(id)updater identifier:(NSString *)identifier {
    TGSetInstallationIdentifier(updater, [identifier stringByAppendingFormat:@".telegram-update.%@", NSUUID.UUID.UUIDString]);
}
+ (void)setRelaunch:(BOOL)relaunch forUpdater:(id)updater {
    objc_setAssociatedObject(updater, @selector(telegramInstallationRelaunch), @(relaunch), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
+ (SPUAppcastItemStateResolver *)resolver:(NSString *)version {
    SUStandardVersionComparator *comparator = [SUStandardVersionComparator defaultComparator];
    return [[SPUAppcastItemStateResolver alloc] initWithHostVersion:version applicationVersionComparator:comparator standardVersionComparator:comparator];
}
+ (SUAppcast *)appcastWithData:(NSData *)data hostVersion:(NSString *)version {
    return [[SUAppcast alloc] initWithXMLData:data relativeToURL:nil stateResolver:[self resolver:version] signingValidationStatus:SPUAppcastSigningValidationStatusSucceeded error:nil];
}
+ (SUAppcastItem *)itemWithProperties:(NSDictionary *)properties hostVersion:(NSString *)version {
    return [[SUAppcastItem alloc] initWithDictionary:properties relativeToURL:nil stateResolver:[self resolver:version] signingValidationStatus:SPUAppcastSigningValidationStatusSucceeded failureReason:nil];
}
@end
