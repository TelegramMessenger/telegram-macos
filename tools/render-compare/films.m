#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>

static CIImage *moment(CGSize size, double turn) {
    CGRect whole = CGRectMake(0, 0, size.width, size.height);
    CGPoint middle = CGPointMake(size.width / 2, size.height / 2);
    double far = size.width / 2, angle = turn * 2 * M_PI;
    CIImage *picture = [CIFilter filterWithName:@"CILinearGradient" withInputParameters:@{
        @"inputPoint0": [CIVector vectorWithX:middle.x + far * cos(angle) Y:middle.y + far * sin(angle)], @"inputColor0": [CIColor colorWithRed:0.95 green:0.55 blue:0.25],
        @"inputPoint1": [CIVector vectorWithX:middle.x - far * cos(angle) Y:middle.y - far * sin(angle)], @"inputColor1": [CIColor colorWithRed:0.15 green:0.35 blue:0.75] }].outputImage;
    for (int index = 0; index < 6; index++) {
        double place = angle * (index % 2 == 0 ? 1 : -1) + index * M_PI / 3, radius = size.height * (0.06 + index * 0.015);
        CIVector *center = [CIVector vectorWithX:middle.x + size.width * 0.35 * cos(place) Y:middle.y + size.height * 0.35 * sin(place)];
        CIImage *ball = [CIFilter filterWithName:@"CIRadialGradient" withInputParameters:@{ @"inputCenter": center, @"inputRadius0": @(radius * 0.9), @"inputRadius1": @(radius),
            @"inputColor0": [CIColor colorWithRed:1 green:index / 6.0 blue:0.4 alpha:0.9], @"inputColor1": [CIColor colorWithRed:1 green:index / 6.0 blue:0.4 alpha:0] }].outputImage;
        picture = [ball imageByCompositingOverImage:picture];
    }
    return [picture imageByCroppingToRect:whole];
}

static BOOL film(CIContext *context, NSURL *url, CGSize size, int seconds) {
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeMPEG4 error:nil];
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{ AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @(size.width), AVVideoHeightKey: @(size.height) }];
    AVAssetWriterInputPixelBufferAdaptor *frames = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @(size.width), (id)kCVPixelBufferHeightKey: @(size.height) }];
    writer.shouldOptimizeForNetworkUse = YES;
    [writer addInput:input];
    if (![writer startWriting]) { return NO; }
    [writer startSessionAtSourceTime:kCMTimeZero];
    for (int index = 0; index < seconds * 30; index++) {
        @autoreleasepool {
            while (!input.readyForMoreMediaData) { [NSThread sleepForTimeInterval:0.002]; }
            CVPixelBufferRef buffer = NULL;
            if (CVPixelBufferPoolCreatePixelBuffer(NULL, frames.pixelBufferPool, &buffer) != kCVReturnSuccess) { return NO; }
            [context render:moment(size, index / (seconds * 30.0)) toCVPixelBuffer:buffer];
            BOOL added = [frames appendPixelBuffer:buffer withPresentationTime:CMTimeMake(index, 30)];
            CVPixelBufferRelease(buffer);
            if (!added) { return NO; }
        }
    }
    [input markAsFinished];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    return writer.status == AVAssetWriterStatusCompleted;
}

int main(int count, const char **words) {
    @autoreleasepool {
        if (count != 2) { return 2; }
        NSURL *folder = [NSURL fileURLWithPath:@(words[1])];
        CIContext *context = [CIContext context];
        CGColorSpaceRef colors = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        BOOL whole = film(context, [folder URLByAppendingPathComponent:@"video.mp4"], CGSizeMake(1280, 720), 3) && film(context, [folder URLByAppendingPathComponent:@"animation.mp4"], CGSizeMake(400, 400), 2)
            && [context writeJPEGRepresentationOfImage:moment(CGSizeMake(1280, 720), 0.1) toURL:[folder URLByAppendingPathComponent:@"photo.jpg"] colorSpace:colors options:@{} error:nil]
            && [context writePNGRepresentationOfImage:moment(CGSizeMake(960, 1280), 0.6) toURL:[folder URLByAppendingPathComponent:@"photo.png"] format:kCIFormatRGBA8 colorSpace:colors options:@{} error:nil];
        CGColorSpaceRelease(colors);
        return whole ? 0 : 1;
    }
}
