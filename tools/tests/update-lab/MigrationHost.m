#import <Cocoa/Cocoa.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSBundle *app = NSBundle.mainBundle;
        NSBundle *framework = [NSBundle bundleWithPath:[app.privateFrameworksPath stringByAppendingPathComponent:@"Sparkle.framework"]];
        NSError *error = nil;
        if (![framework loadAndReturnError:&error]) {
            NSLog(@"Cannot load installed Sparkle: %@", error);
            return 2;
        }
        Class type = NSClassFromString(@"SPUUpdater") ?: NSClassFromString(@"SUBasicUpdateDriver");
        if (type == Nil) {
            return 3;
        }
        NSDictionary *evidence = @{@"version": [app objectForInfoDictionaryKey:@"CFBundleVersion"], @"framework": [[NSBundle bundleForClass:type] objectForInfoDictionaryKey:@"CFBundleShortVersionString"]};
        NSData *data = [NSJSONSerialization dataWithJSONObject:evidence options:0 error:nil];
        [[NSFileHandle fileHandleWithStandardOutput] writeData:data];
        if (argc == 2 && strcmp(argv[1], "--hold") == 0) {
            [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
            NSDictionary *entry = @{@"version": [app objectForInfoDictionaryKey:@"CFBundleVersion"], @"path": app.bundlePath, @"pid": @(getpid())};
            NSMutableData *launch = [[NSJSONSerialization dataWithJSONObject:entry options:0 error:nil] mutableCopy];
            [launch appendData:[@"\n" dataUsingEncoding:NSUTF8StringEncoding]];
            [launch writeToFile:[app.bundlePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"launches.jsonl"] atomically:YES];
            [NSApplication.sharedApplication run];
        }
    }
    return 0;
}
