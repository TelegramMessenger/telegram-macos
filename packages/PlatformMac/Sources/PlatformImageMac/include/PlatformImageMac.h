#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

CFTypeRef _Nullable ImageDecodeCreateDisplayConverter(CGColorSpaceRef source, CGColorSpaceRef destination) CF_RETURNS_RETAINED;
bool ImageDecodeConvertBitmapContextInPlace(CFTypeRef converter, CGContextRef context);

CFDataRef _Nullable ImageDecodePDFObjectCopyName(CGPDFObjectRef object) CF_RETURNS_RETAINED;
CFDataRef _Nullable ImageDecodePDFStringCopyBytes(CGPDFStringRef string) CF_RETURNS_RETAINED;
bool ImageDecodeFlateMeasure(CFDataRef data, size_t offset, size_t limit, size_t *length, size_t *consumed);
void ImageDecodePDFDictionaryApply(CGPDFDictionaryRef dictionary, void (^CF_NOESCAPE body)(CFDataRef key, CGPDFObjectRef object));

NS_ASSUME_NONNULL_END
