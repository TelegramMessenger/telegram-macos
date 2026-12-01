#import "LocalInstallerAgent.h"
#import <signal.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *root = @(argv[1]);
        NSString *app = [root stringByAppendingPathComponent:@"Target.app"];
        NSString *contents = [app stringByAppendingPathComponent:@"Contents"];
        NSString *executable = [contents stringByAppendingPathComponent:@"MacOS/Target"];
        NSFileManager *files = NSFileManager.defaultManager;
        [files createDirectoryAtPath:executable.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [files copyItemAtPath:@"/bin/sleep" toPath:executable error:nil];
        [@{@"CFBundleExecutable": @"Target", @"CFBundleIdentifier": @"org.telegram.agent-test", @"CFBundleVersion": @"100", @"CFBundlePackageType": @"APPL", @"LSUIElement": @YES} writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES];
        NSTask *target = [NSTask new];
        target.launchPath = executable;
        target.arguments = @[@"5"];
        [target launch];
        usleep(20000);
        __block int replies = 0;
        __block BOOL terminated = YES;
        TGLocalInstallerAgent *agent = [[TGLocalInstallerAgent alloc] initWithFailure:^(NSError *error) { exit(2); }];
        [agent registerApplicationBundlePath:app reply:^(BOOL dead) { terminated = dead; replies++; }];
        if (terminated || replies != 1 || !target.running) return 3;
        __block int completions = 0;
        [agent listenForTerminationWithCompletion:^{ completions++; }];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:0.05];
        while (deadline.timeIntervalSinceNow > 0) [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:deadline];
        if (completions != 0 || !target.running) return 4;
        kill(target.processIdentifier, SIGTERM);
        deadline = [NSDate dateWithTimeIntervalSinceNow:2];
        while (completions == 0 && deadline.timeIntervalSinceNow > 0) [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        if (completions != 1) return 5;
        [agent invalidate];
        TGLocalInstallerAgent *deadAgent = [[TGLocalInstallerAgent alloc] initWithFailure:^(NSError *error) { exit(6); }];
        [deadAgent registerApplicationBundlePath:app reply:^(BOOL dead) { terminated = dead; }];
        if (!terminated) return 7;
        [deadAgent listenForTerminationWithCompletion:^{ completions++; }];
        if (completions != 2) return 8;
        [deadAgent invalidate];
        NSLog(@"PASS live target, termination delivery, exactly-once reply, already-exited target");
    }
    return 0;
}
