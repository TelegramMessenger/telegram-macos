#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Accelerate/Accelerate.h>

NS_ASSUME_NONNULL_BEGIN

vImageConverterRef _Nullable ImageDecodeCreateDisplayConverter(CGColorSpaceRef source, CGColorSpaceRef destination) CF_RETURNS_RETAINED;
bool ImageDecodeConvertBitmapContextInPlace(vImageConverterRef converter, CGContextRef context);

CFDataRef _Nullable ImageDecodePDFDictionaryCopyName(CGPDFDictionaryRef dictionary, const char *key) CF_RETURNS_RETAINED;
CFDataRef _Nullable ImageDecodePDFArrayCopyName(CGPDFArrayRef array, size_t index) CF_RETURNS_RETAINED;
CFDataRef _Nullable ImageDecodePDFObjectCopyName(CGPDFObjectRef object) CF_RETURNS_RETAINED;
CFDataRef _Nullable ImageDecodePDFStringCopyBytes(CGPDFStringRef string) CF_RETURNS_RETAINED;
bool ImageDecodeFlateMeasure(CFDataRef data, size_t offset, size_t limit, size_t *length, size_t *consumed);
bool ImageDecodeUserHomeIsUnreadable(void);
void ImageDecodePDFDictionaryApply(CGPDFDictionaryRef dictionary, void (^CF_NOESCAPE body)(CFDataRef key, CGPDFObjectRef object));

NSArray<NSString *> *ImageDecodeLoadedFrameworks(void);
NSArray<NSString *> *ImageDecodeAppKitLoadBacktrace(void);

@interface ImageDecodeWebP : NSObject
@property (nonatomic, readonly) NSUInteger width;
@property (nonatomic, readonly) NSUInteger height;
@property (nonatomic, readonly) NSUInteger frameCount;
@property (nonatomic, readonly) NSUInteger decodedFrameCount;
@property (nonatomic, readonly) NSUInteger nativeAllocationBytes;
@property (nonatomic, readonly) NSUInteger nativeAllocationPeak;
@property (nonatomic, readonly) NSUInteger nativeAllocationLimit;
@property (nonatomic, readonly) BOOL nativeAllocationLimitExceeded;
- (nullable instancetype)initWithData:(NSData *)data;
- (NSTimeInterval)frameDurationAtIndex:(NSUInteger)index;
- (nullable CGImageRef)createFrameAtIndex:(NSUInteger)index CF_RETURNS_RETAINED;
@end

NS_ASSUME_NONNULL_END
