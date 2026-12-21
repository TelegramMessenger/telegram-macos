#import <Foundation/Foundation.h>
#import "SPUInstallerAgentProtocol.h"

extern BOOL TGInstallationRelaunches;

@interface TGLocalInstallerAgent : NSObject <SPUInstallerAgentProtocol>
+ (BOOL)isApplicationReopenedAtBundlePath:(NSString *)path;
+ (BOOL)quitReopenedApplicationAtBundlePath:(NSString *)path timeout:(NSTimeInterval)timeout;
- (instancetype)initWithFailure:(void (^)(NSError *))failure;
- (void)invalidate;
@end
