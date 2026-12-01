#import <Foundation/Foundation.h>
#import "SPUInstallerAgentProtocol.h"

@interface TGLocalInstallerAgent : NSObject <SPUInstallerAgentProtocol>
- (instancetype)initWithFailure:(void (^)(NSError *))failure;
- (void)invalidate;
@end
