#import "AppLabCapture.h"

#if DEBUG
CGImageRef AppLabCaptureWindows(CGRect bounds, NSArray<NSNumber *> *windowIDs) {
    CFMutableArrayRef windows = CFArrayCreateMutable(kCFAllocatorDefault, 0, NULL);
    if (windows == NULL) {
        return NULL;
    }
    for (NSNumber *windowID in windowIDs) {
        CFArrayRef window = CGWindowListCreate(kCGWindowListOptionIncludingWindow, windowID.unsignedIntValue);
        if (window != NULL) {
            if (CFArrayGetCount(window) == 1) {
                CFArrayAppendValue(windows, CFArrayGetValueAtIndex(window, 0));
            }
            CFRelease(window);
        }
    }
    CGImageRef image = CGWindowListCreateImageFromArray(bounds, windows, kCGWindowImageBoundsIgnoreFraming);
    CFRelease(windows);
    return image;
}
#endif
