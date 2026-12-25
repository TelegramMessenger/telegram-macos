#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <sys/socket.h>
#import <sys/un.h>

typedef void (*SetWindowLocation)(CGEventRef, CGPoint);
typedef CGImageRef (*WindowImage)(CGRect, uint32_t, uint32_t, uint32_t);

static double seconds(uint64_t ticks) {
    static mach_timebase_info_data_t base;
    if (base.denom == 0) { mach_timebase_info(&base); }
    return (double)ticks * base.numer / base.denom / 1e9;
}

static uint64_t ticks(double value) {
    static mach_timebase_info_data_t base;
    if (base.denom == 0) { mach_timebase_info(&base); }
    return (uint64_t)(value * 1e9 * base.denom / base.numer);
}

static NSWindow *mainWindow(void) {
    NSWindow *best = nil;
    for (NSWindow *window in NSApp.windows) {
        if (window.level != NSNormalWindowLevel || !(window.styleMask & NSWindowStyleMaskTitled)) { continue; }
        if (!best || window.frame.size.width * window.frame.size.height > best.frame.size.width * best.frame.size.height) { best = window; }
    }
    return best;
}

static NSPoint pointInWindow(NSWindow *window, NSDictionary *step) {
    return NSMakePoint([step[@"x"] doubleValue], window.contentView.frame.size.height - [step[@"y"] doubleValue]);
}

static void place(NSWindow *window, NSPoint topLeft, NSDictionary *size) {
    double width = [size[@"w"] doubleValue], height = [size[@"h"] doubleValue];
    for (int turn = 0; turn < 3 && !NSEqualSizes(window.contentView.frame.size, NSMakeSize(width, height)); turn++) {
        double whole = height + NSHeight(window.frame) - NSHeight(window.contentView.frame);
        [window setFrame:NSMakeRect(topLeft.x, topLeft.y - whole, width, whole) display:YES];
    }
    [window setFrameTopLeftPoint:topLeft];
}

static NSEvent *wheel(NSWindow *window, NSDictionary *step) {
    static SetWindowLocation locate;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ locate = (SetWindowLocation)dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation"); });
    CGEventRef event = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, [step[@"dy"] intValue]);
    NSPoint point = pointInWindow(window, step), screen = [window convertPointToScreen:point];
    CGEventSetLocation(event, CGPointMake(screen.x, NSMaxY(NSScreen.screens[0].frame) - screen.y));
    CGEventSetIntegerValueField(event, kCGScrollWheelEventIsContinuous, step[@"phase"] || step[@"momentum"] ? 1 : 0);
    CGEventSetIntegerValueField(event, kCGScrollWheelEventScrollPhase, [step[@"phase"] longLongValue]);
    CGEventSetIntegerValueField(event, kCGScrollWheelEventMomentumPhase, [step[@"momentum"] longLongValue]);
    CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointer, window.windowNumber);
    CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, window.windowNumber);
    CGEventSetIntegerValueField(event, (CGEventField)51, window.windowNumber);
    CGEventSetTimestamp(event, (CGEventTimestamp)(seconds(mach_absolute_time()) * 1e9));
    if (locate) { locate(event, point); }
    NSEvent *result = [NSEvent eventWithCGEvent:event];
    CFRelease(event);
    return result;
}

static void play(NSWindow *window, NSDictionary *step) {
    NSString *kind = step[@"kind"];
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSInteger number = window.windowNumber;
    if ([kind isEqual:@"wheel"]) {
        [NSApp postEvent:wheel(window, step) atStart:NO];
    } else if ([kind isEqual:@"move"] || [kind isEqual:@"down"] || [kind isEqual:@"up"]) {
        NSEventType type = [kind isEqual:@"move"] ? NSEventTypeMouseMoved : [kind isEqual:@"down"] ? NSEventTypeLeftMouseDown : NSEventTypeLeftMouseUp;
        [NSApp postEvent:[NSEvent mouseEventWithType:type location:pointInWindow(window, step) modifierFlags:0 timestamp:now windowNumber:number context:nil eventNumber:0 clickCount:1 pressure:1] atStart:NO];
    } else if ([kind isEqual:@"key"]) {
        for (NSNumber *type in @[@(NSEventTypeKeyDown), @(NSEventTypeKeyUp)]) {
            [NSApp postEvent:[NSEvent keyEventWithType:type.unsignedIntegerValue location:NSZeroPoint modifierFlags:[step[@"flags"] unsignedIntegerValue] timestamp:now windowNumber:number context:nil
                                            characters:step[@"text"] charactersIgnoringModifiers:step[@"text"] isARepeat:NO keyCode:[step[@"code"] unsignedShortValue]] atStart:NO];
        }
    } else if ([kind isEqual:@"size"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            place(window, NSMakePoint(NSMinX(window.frame), NSMaxY(window.frame)), step);
        });
    } else if ([kind isEqual:@"dark"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSApp.appearance = !step[@"on"] ? nil : [NSAppearance appearanceNamed:[step[@"on"] boolValue] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        });
    }
}

static NSDictionary *state(void) {
    NSWindow *window = mainWindow();
    if (!window) { return @{ @"windows": @0 }; }
    NSSize content = window.contentView.frame.size, screen = (window.screen ?: NSScreen.mainScreen).visibleFrame.size;
    return @{ @"windows": @(NSApp.windows.count), @"number": @(window.windowNumber), @"width": @(content.width), @"height": @(content.height), @"chrome": @(NSHeight(window.frame) - content.height), @"scale": @(window.backingScaleFactor),
              @"screen": @[@(screen.width), @(screen.height)], @"hz": @(window.screen.maximumFramesPerSecond), @"space": window.colorSpace.localizedName ?: @"", @"key": @(window.isKeyWindow), @"active": @(NSApp.isActive),
              @"visible": @((window.occlusionState & NSWindowOcclusionStateVisible) != 0), @"metal": @(NSClassFromString(@"CAMetalLayer") != nil) };
}

static CGImageRef windowImage(uint32_t number, CGRect rect) {
    static WindowImage take;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ take = (WindowImage)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage"); });
    return take ? take(rect, kCGWindowListOptionIncludingWindow, number, kCGWindowImageBoundsIgnoreFraming | kCGWindowImageBestResolution) : NULL;
}

static uint64_t fingerprint(CGImageRef image) {
    NSData *data = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
    uint64_t sum = 14695981039346656037ULL;
    const uint8_t *bytes = data.bytes;
    for (NSUInteger index = 0; index + 8 <= data.length; index += 8) {
        uint64_t word;
        memcpy(&word, bytes + index, 8);
        sum = (sum ^ word) * 1099511628211ULL;
    }
    return sum;
}

static NSArray *watch(uint32_t number, CGRect rect, double rate, uint64_t end) {
    NSMutableArray *seen = [NSMutableArray array];
    for (uint64_t next = mach_absolute_time(); next < end; next = MAX(next + ticks(1 / rate), mach_absolute_time())) {
        mach_wait_until(next);
        @autoreleasepool {
            uint64_t asked = mach_absolute_time();
            CGImageRef image = windowImage(number, rect);
            if (!image) { return @[]; }
            [seen addObject:@[@(asked), @(mach_absolute_time()), [NSString stringWithFormat:@"%llx", fingerprint(image)]]];
            CGImageRelease(image);
        }
    }
    return seen;
}

static BOOL savePicture(NSWindow *window, NSString *path) {
    CGImageRef image = windowImage((uint32_t)window.windowNumber, CGRectNull);
    if (!image) { return NO; }
    NSData *data = [[[NSBitmapImageRep alloc] initWithCGImage:image] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CGImageRelease(image);
    return [data writeToFile:path atomically:YES];
}

static NSDictionary *answer(NSDictionary *request) {
    NSString *command = request[@"command"];
    if ([command isEqual:@"play"]) {
        __block NSWindow *window;
        __block CGRect strip = CGRectZero;
        NSDictionary *watched = request[@"watch"];
        dispatch_sync(dispatch_get_main_queue(), ^{
            window = mainWindow();
            NSPoint origin = [window convertPointToScreen:NSMakePoint([watched[@"x"] doubleValue], window.contentView.frame.size.height - [watched[@"y"] doubleValue])];
            strip = CGRectMake(origin.x, NSMaxY(NSScreen.screens[0].frame) - origin.y, [watched[@"w"] doubleValue], [watched[@"h"] doubleValue]);
        });
        if (!window) { return @{ @"error": @"no window" }; }
        NSMutableArray *times = [NSMutableArray array];
        uint64_t start = mach_absolute_time() + ticks(0.02);
        NSUInteger played = 0;
        dispatch_group_t watching = dispatch_group_create();
        __block NSArray *frames = @[];
        if (watched) {
            uint32_t number = (uint32_t)window.windowNumber;
            uint64_t end = start + ticks([watched[@"seconds"] doubleValue]);
            dispatch_group_async(watching, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ frames = watch(number, strip, [watched[@"rate"] doubleValue], end); });
        }
        for (NSDictionary *step in request[@"steps"]) {
            mach_wait_until(start + ticks([step[@"at"] doubleValue]));
            [times addObject:@(mach_absolute_time())];
            play(window, step);
            if (++played == [request[@"steps"] count] / 2 && request[@"picture"]) {
                dispatch_async(dispatch_get_main_queue(), ^{ savePicture(window, request[@"picture"]); });
            }
        }
        dispatch_group_wait(watching, DISPATCH_TIME_FOREVER);
        return @{ @"times": times, @"frames": frames, @"tick": @(seconds(1000000000) / 1e9) };
    }
    __block NSDictionary *result;
    dispatch_sync(dispatch_get_main_queue(), ^{
        NSWindow *window = mainWindow();
        if ([command isEqual:@"show"]) {
            NSRect screen = window.screen ? window.screen.visibleFrame : NSScreen.mainScreen.visibleFrame;
            place(window, NSMakePoint(NSMinX(screen) + (request[@"x"] ? [request[@"x"] doubleValue] : 40), NSMaxY(screen) - 40), request);
            [NSApp activateIgnoringOtherApps:YES];
            [window makeKeyAndOrderFront:nil];
        } else if ([command isEqual:@"hide"]) {
            [window orderOut:nil];
        } else if ([command isEqual:@"picture"] && !savePicture(window, request[@"path"])) {
            result = @{ @"error": @"no picture of the window" };
            return;
        }
        result = state();
    });
    return result;
}

static NSData *line(int client) {
    NSMutableData *data = [NSMutableData data];
    char part[4096];
    for (ssize_t count = 0; (count = read(client, part, sizeof(part))) > 0;) {
        [data appendBytes:part length:(NSUInteger)count];
        if (part[count - 1] == '\n') { break; }
    }
    return data;
}

static void serve(NSString *path) {
    int listener = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    if (listener < 0 || strlcpy(address.sun_path, path.fileSystemRepresentation, sizeof(address.sun_path)) >= sizeof(address.sun_path)) { return; }
    unlink(address.sun_path);
    if (bind(listener, (struct sockaddr *)&address, sizeof(address)) != 0 || listen(listener, 1) != 0) { return; }
    while (true) {
        NSFileHandle *client = [[NSFileHandle alloc] initWithFileDescriptor:accept(listener, NULL, NULL) closeOnDealloc:YES];
        @autoreleasepool {
            NSDictionary *request = [NSJSONSerialization JSONObjectWithData:line(client.fileDescriptor) options:0 error:nil];
            NSDictionary *reply = [request isKindOfClass:NSDictionary.class] ? answer(request) : @{ @"error": @"not a request" };
            [client writeData:[NSJSONSerialization dataWithJSONObject:reply options:0 error:nil]];
        }
    }
}

__attribute__((constructor)) static void start(void) {
    NSString *path = NSProcessInfo.processInfo.environment[@"RENDER_COMPARE_SOCKET"];
    unsetenv("DYLD_INSERT_LIBRARIES");
    if (path.length == 0) { return; }
    NSThread *thread = [[NSThread alloc] initWithBlock:^{ serve(path); }];
    thread.qualityOfService = NSQualityOfServiceUserInteractive;
    [thread start];
}
