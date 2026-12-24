#import "PlatformMacSystem.h"
#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <sys/sysctl.h>

typedef int (*MainConnection)(void);
typedef CGError (*NewRegion)(const CGRect *, void **);
typedef CGError (*SetCaptureExcludeShape)(int, int, void *);
typedef void (*ReleaseRegion)(void *);

@protocol MacLayerFilter
+ (nullable NSObject *)filterWithType:(NSString *)type;
@end

static NSString *systemString(const char *name) {
    size_t length = 0;
    if (sysctlbyname(name, NULL, &length, NULL, 0) != 0 || length == 0) return @"";
    NSMutableData *data = [NSMutableData dataWithLength:length + 1];
    if (sysctlbyname(name, data.mutableBytes, &length, NULL, 0) != 0) return @"";
    return @((const char *)data.bytes);
}

static NSString *productName(void) {
    io_registry_entry_t entry = IORegistryEntryFromPath(MACH_PORT_NULL, "IODeviceTree:/product");
    if (entry == 0) return nil;
    NSData *data = CFBridgingRelease(IORegistryEntryCreateCFProperty(entry, CFSTR("product-name"), kCFAllocatorDefault, 0));
    IOObjectRelease(entry);
    if (![data isKindOfClass:NSData.class]) return nil;
    NSString *name = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    name = [[name componentsSeparatedByString:@"\0"].firstObject componentsSeparatedByString:@" ("].firstObject;
    return name.length > 0 ? name : nil;
}

static NSString *sourceLanguage(TISInputSourceRef source) {
    NSArray *languages = source ? (__bridge NSArray *)TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) : nil;
    return languages.firstObject;
}

static NSArray<NSString *> *sourceLanguages(BOOL (^accepts)(TISInputSourceRef source)) {
    NSArray *sources = CFBridgingRelease(TISCreateInputSourceList(NULL, false));
    NSMutableArray<NSString *> *languages = [NSMutableArray array];
    for (id source in sources) {
        NSString *language = accepts((__bridge TISInputSourceRef)source) ? sourceLanguage((__bridge TISInputSourceRef)source) : nil;
        if (language) [languages addObject:language];
    }
    return languages;
}

@implementation MacSystem

+ (NSString *)deviceModelName {
    NSString *name = productName();
    if (name) {
        NSString *chip = systemString("machdep.cpu.brand_string");
        return [chip hasPrefix:@"Apple "] ? [name stringByAppendingString:[chip substringFromIndex:5]] : name;
    }
    NSString *model = [systemString("hw.model") componentsSeparatedByCharactersInSet:NSCharacterSet.letterCharacterSet.invertedSet].firstObject;
    NSDictionary<NSString *, NSString *> *names = @{@"MacBookPro": @"MacBook Pro", @"MacBookAir": @"MacBook Air", @"Macmini": @"Mac mini", @"MacPro": @"Mac Pro", @"iMacPro": @"iMac Pro"};
    return names[model] ?: model ?: @"";
}

+ (NSArray<NSString *> *)keyboardLanguages {
    return sourceLanguages(^BOOL(TISInputSourceRef source) { return YES; });
}

+ (NSArray<NSString *> *)typingLanguages {
    return sourceLanguages(^BOOL(TISInputSourceRef source) {
        return [(__bridge NSString *)TISGetInputSourceProperty(source, kTISPropertyInputSourceCategory) isEqualToString:(__bridge NSString *)kTISCategoryKeyboardInputSource];
    });
}

+ (NSString *)keyboardLanguage {
    id source = CFBridgingRelease(TISCopyCurrentKeyboardInputSource());
    return sourceLanguage((__bridge TISInputSourceRef)source);
}

+ (NSObject *)layerFilter:(NSString *)type {
    Class filter = NSClassFromString(@"CAFilter");
    return [filter respondsToSelector:@selector(filterWithType:)] ? [(Class<MacLayerFilter>)filter filterWithType:type] : nil;
}

+ (CALayer *)backdropLayer {
    Class backdrop = NSClassFromString(@"CABackdropLayer");
    return [backdrop isSubclassOfClass:CALayer.class] ? [[backdrop alloc] init] : nil;
}

+ (NSTimeInterval)idleTime {
    return CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGAnyInputEventType);
}

+ (BOOL)setCaptureExclusion:(CGRect)rect windowNumber:(NSInteger)windowNumber {
    MainConnection connection = (MainConnection)dlsym(RTLD_DEFAULT, "CGSMainConnectionID");
    NewRegion newRegion = (NewRegion)dlsym(RTLD_DEFAULT, "CGSNewRegionWithRect");
    SetCaptureExcludeShape setShape = (SetCaptureExcludeShape)dlsym(RTLD_DEFAULT, "CGSSetWindowCaptureExcludeShape");
    ReleaseRegion releaseRegion = (ReleaseRegion)dlsym(RTLD_DEFAULT, "CGSReleaseRegion");
    if (!connection || !newRegion || !setShape || !releaseRegion) return NO;
    if (CGRectIsNull(rect)) return setShape(connection(), (int)windowNumber, NULL) == kCGErrorSuccess;
    void *region = NULL;
    if (newRegion(&rect, &region) != kCGErrorSuccess) return NO;
    CGError error = setShape(connection(), (int)windowNumber, region);
    releaseRegion(region);
    return error == kCGErrorSuccess;
}

@end

@implementation MacPreviewTransition

- (id)transitionImage {
    return nil;
}

- (id)previewPanel:(id)panel transitionImageForPreviewItem:(id)item contentRect:(NSRect *)contentRect {
    return [self transitionImage];
}

@end
