#import "ImageDecodeNative.h"
#import "ImageDecodeWebPBudget.h"
#import "decode.h"
#import "demux.h"

@implementation ImageDecodeWebP {
    NSData *_data;
    WebPAnimDecoder *_decoder;
    CGImageRef _stillFrame;
    WebPDemuxer *_demux;
    NSUInteger _nextFrame;
    CGColorSpaceRef _colorSpace;
    ImageDecodeWebPBudget *_budget;
    NSUInteger _metadataBudget;
}

- (nullable instancetype)initWithData:(NSData *)data {
    self = [super init];
    if (self == nil) return nil;
    if (data.length > (NSUIntegerMax - 65536) / 8) return nil;
    _data = data;
    _metadataBudget = data.length * 8 + 65536;
    _budget = ImageDecodeWebPBudgetCreate(_metadataBudget);
    if (_budget == NULL) return nil;
    WebPData input = {data.bytes, data.length};
    ImageDecodeWebPBudget *previous = ImageDecodeWebPBudgetBegin(_budget, _metadataBudget);
    _demux = WebPDemux(&input);
    ImageDecodeWebPBudgetEnd(previous);
    if (_demux == NULL || ImageDecodeWebPBudgetInvalidFree(_budget)) return nil;
    _width = WebPDemuxGetI(_demux, WEBP_FF_CANVAS_WIDTH);
    _height = WebPDemuxGetI(_demux, WEBP_FF_CANVAS_HEIGHT);
    _frameCount = WebPDemuxGetI(_demux, WEBP_FF_FRAME_COUNT);
    if (_width == 0 || _height == 0 || _width > 16384 || _height > 16384 || _width * _height > 16777216 || _frameCount == 0 || _frameCount > 4096) return nil;
    _colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    return self;
}

- (void)dealloc {
    if (_stillFrame != NULL) CGImageRelease(_stillFrame);
    if (_decoder != NULL) WebPAnimDecoderDelete(_decoder);
    if (_demux != NULL) WebPDemuxDelete(_demux);
    if (_colorSpace != NULL) CGColorSpaceRelease(_colorSpace);
    ImageDecodeWebPBudgetRelease(_budget);
}

- (NSUInteger)nativeAllocationBytes { return ImageDecodeWebPBudgetBytes(_budget); }
- (NSUInteger)nativeAllocationPeak { return ImageDecodeWebPBudgetPeak(_budget); }
- (NSUInteger)nativeAllocationLimit { return ImageDecodeWebPBudgetLimit(_budget); }
- (BOOL)nativeAllocationLimitExceeded { return ImageDecodeWebPBudgetExceeded(_budget); }

- (NSTimeInterval)frameDurationAtIndex:(NSUInteger)index {
    WebPIterator frame;
    if (index >= _frameCount || !WebPDemuxGetFrame(_demux, (int)index + 1, &frame)) return 0;
    NSTimeInterval duration = frame.duration / 1000.0;
    WebPDemuxReleaseIterator(&frame);
    return duration;
}

- (nullable CGImageRef)createFrameAtIndex:(NSUInteger)index {
    if (index >= _frameCount) return NULL;
    if (_stillFrame != NULL) return CGImageRetain(_stillFrame);
    ImageDecodeWebPBudget *previous = ImageDecodeWebPBudgetBegin(_budget, _metadataBudget + _width * _height * 36);
    CGImageRef result = [self createAdmittedFrameAtIndex:index];
    if (result == NULL || ImageDecodeWebPBudgetInvalidFree(_budget) || self.nativeAllocationBytes > _metadataBudget + _width * _height * 12) {
        if (_decoder != NULL) WebPAnimDecoderDelete(_decoder);
        _decoder = NULL;
        _nextFrame = 0;
        if (result != NULL) CGImageRelease(result);
        result = NULL;
    } else if (_frameCount == 1) {
        _stillFrame = CGImageRetain(result);
        WebPAnimDecoderDelete(_decoder);
        _decoder = NULL;
    }
    ImageDecodeWebPBudgetEnd(previous);
    return result;
}

- (nullable CGImageRef)createAdmittedFrameAtIndex:(NSUInteger)index {
    if (_decoder == NULL) {
        WebPData input = {_data.bytes, _data.length};
        WebPAnimDecoderOptions options;
        if (!WebPAnimDecoderOptionsInit(&options)) return NULL;
        options.color_mode = MODE_bgrA;
        options.use_threads = 0;
        _decoder = WebPAnimDecoderNew(&input, &options);
        if (_decoder == NULL) return NULL;
    }
    if (index < _nextFrame) {
        WebPAnimDecoderReset(_decoder);
        _nextFrame = 0;
    }
    uint8_t *pixels = NULL;
    int timestamp = 0;
    while (_nextFrame <= index) {
        if (!WebPAnimDecoderGetNext(_decoder, &pixels, &timestamp)) return NULL;
        _nextFrame += 1;
        _decodedFrameCount += 1;
    }
    CFDataRef data = CFDataCreate(kCFAllocatorDefault, pixels, _width * _height * 4);
    if (data == NULL) return NULL;
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CFRelease(data);
    if (provider == NULL) return NULL;
    CGImageRef image = CGImageCreate(_width, _height, 8, 32, _width * 4, _colorSpace, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, provider, NULL, true, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    return image;
}
@end
