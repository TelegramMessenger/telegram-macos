#import "ImageDecodeNative.h"
#import "ImageDecodeWebPDecoder.h"

@implementation ImageDecodeWebP {
    NSData *_data;
    ImageDecodeWebPDecoder *_decoder;
    CGImageRef _stillFrame;
    CGColorSpaceRef _colorSpace;
}

- (nullable instancetype)initWithData:(NSData *)data {
    self = [super init];
    if (self == nil) return nil;
    _data = data;
    _decoder = ImageDecodeWebPDecoderCreateNoCopy(data.bytes, data.length);
    if (_decoder == NULL) return nil;
    _width = ImageDecodeWebPDecoderWidth(_decoder);
    _height = ImageDecodeWebPDecoderHeight(_decoder);
    _frameCount = ImageDecodeWebPDecoderFrameCount(_decoder);
    _colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    return self;
}

- (void)dealloc {
    if (_stillFrame != NULL) CGImageRelease(_stillFrame);
    ImageDecodeWebPDecoderRelease(_decoder);
    if (_colorSpace != NULL) CGColorSpaceRelease(_colorSpace);
}

- (NSUInteger)decodedFrameCount { return ImageDecodeWebPDecoderDecodedFrameCount(_decoder); }
- (NSUInteger)nativeAllocationBytes { return ImageDecodeWebPDecoderAllocationBytes(_decoder); }
- (NSUInteger)nativeAllocationPeak { return ImageDecodeWebPDecoderAllocationPeak(_decoder); }
- (NSUInteger)nativeAllocationLimit { return ImageDecodeWebPDecoderAllocationLimit(_decoder); }
- (BOOL)nativeAllocationLimitExceeded { return ImageDecodeWebPDecoderAllocationLimitExceeded(_decoder); }

- (NSTimeInterval)frameDurationAtIndex:(NSUInteger)index {
    return ImageDecodeWebPDecoderFrameDuration(_decoder, index);
}

- (nullable CGImageRef)createFrameAtIndex:(NSUInteger)index {
    if (index >= _frameCount) return NULL;
    if (_stillFrame != NULL) return CGImageRetain(_stillFrame);
    size_t count = _width * _height * 4;
    uint8_t *pixels = malloc(count);
    if (pixels == NULL) return NULL;
    if (!ImageDecodeWebPDecoderCopyFrame(_decoder, index, pixels, count)) {
        free(pixels);
        return NULL;
    }
    CFDataRef data = CFDataCreateWithBytesNoCopy(kCFAllocatorDefault, pixels, count, kCFAllocatorMalloc);
    if (data == NULL) {
        free(pixels);
        return NULL;
    }
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CFRelease(data);
    if (provider == NULL) return NULL;
    CGImageRef image = CGImageCreate(_width, _height, 8, 32, _width * 4, _colorSpace, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, provider, NULL, true, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    if (_frameCount == 1) _stillFrame = CGImageRetain(image);
    return image;
}
@end
