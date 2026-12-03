#import <Cocoa/Cocoa.h>
#import "InstallerProgressAppController.h"
#import "InstallerProgressDelegate.h"

@interface TGInstallerAgentDelegate : NSObject <InstallerProgressDelegate>
@end

@implementation TGInstallerAgentDelegate
- (void)loadLocalizationStringsFromHost:(SUHost *)host copiedApplication:(BOOL)copiedApplication {}
- (void)installerProgressShouldDisplayWithHost:(SUHost *)host {}
- (void)installerProgressShouldStop {}
@end

int main(int argc, const char *argv[])
{
    @autoreleasepool {
        TGInstallerAgentDelegate *delegate = [TGInstallerAgentDelegate new];
        InstallerProgressAppController *controller = [[InstallerProgressAppController alloc] initWithApplication:NSApplication.sharedApplication arguments:NSProcessInfo.processInfo.arguments delegate:delegate];
        signal(SIGTERM, SIG_IGN);
        dispatch_source_t termination = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(termination, ^{
            [controller cleanupAndExitWithStatus:SIGTERM error:nil];
        });
        dispatch_resume(termination);
        [controller run];
    }
    return EXIT_SUCCESS;
}
