#import <Cocoa/Cocoa.h>

int main(void) {
    @autoreleasepool {
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSBundle *bundle = NSBundle.mainBundle;
        NSString *path = [bundle.bundlePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"launches.jsonl"];
        NSDictionary *entry = @{@"version": [bundle objectForInfoDictionaryKey:@"CFBundleVersion"], @"path": bundle.bundlePath, @"pid": @(getpid())};
        NSMutableData *data = [[NSJSONSerialization dataWithJSONObject:entry options:0 error:nil] mutableCopy];
        [data appendData:[@"\n" dataUsingEncoding:NSUTF8StringEncoding]];
        if (![NSFileManager.defaultManager fileExistsAtPath:path]) {
            [NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:nil];
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
        [handle seekToEndOfFile];
        [handle writeData:data];
        [handle closeFile];
        [NSApplication.sharedApplication run];
    }
    return 0;
}
