#import "TGGifConverter.h"
#import <AVFoundation/AVFoundation.h>
#import <math.h>

@implementation TGGifConverterFrame {
    CGImageRef _image;
}

- (instancetype)initWithImage:(CGImageRef)image duration:(NSTimeInterval)duration {
    self = [super init];
    if (self != nil) {
        _image = CGImageRetain(image);
        _duration = duration;
    }
    return self;
}

- (CGImageRef)image {
    return _image;
}

- (void)dealloc {
    CGImageRelease(_image);
}

@end

@implementation TGGifConverter

+ (void)convertFramesWithCount:(NSUInteger)frameCount size:(CGSize)size exportPath:(NSString *)exportPath frameProvider:(TGGifConverterFrame * _Nullable (^)(NSUInteger))frameProvider completionHandler:(void (^)(NSString *))completionHandler errorHandler:(dispatch_block_t)errorHandler cancelHandler:(BOOL (^)(void))cancelHandler {
    if (NSThread.isMainThread || frameCount == 0 || frameCount > 4096 || !isfinite(size.width) || !isfinite(size.height) || size.width < 1 || size.height < 1 || size.width > 8192 || size.height > 8192 || floor(size.width) != size.width || floor(size.height) != size.height || size.width * size.height > 16777216) {
        errorHandler();
        return;
    }
    if (cancelHandler()) {
        return;
    }

    [NSFileManager.defaultManager removeItemAtPath:exportPath error:nil];
    NSURL *url = [NSURL fileURLWithPath:exportPath];
    NSError *error = nil;
    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:url fileType:AVFileTypeMPEG4 error:&error];
    if (writer == nil || error != nil) {
        errorHandler();
        return;
    }
    writer.shouldOptimizeForNetworkUse = YES;
    NSDictionary *settings = @{
        AVVideoCodecKey: AVVideoCodecH264,
        AVVideoWidthKey: @(size.width),
        AVVideoHeightKey: @(size.height),
        AVVideoCompressionPropertiesKey: @{
            AVVideoAverageBitRateKey: @512000,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoAllowFrameReorderingKey: @NO
        }
    };
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
    input.expectsMediaDataInRealTime = NO;
    if (![writer canAddInput:input]) {
        [NSFileManager.defaultManager removeItemAtPath:exportPath error:nil];
        errorHandler();
        return;
    }
    [writer addInput:input];
    NSDictionary *attributes = @{
        (NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
        (NSString *)kCVPixelBufferWidthKey: @(size.width),
        (NSString *)kCVPixelBufferHeightKey: @(size.height),
        (NSString *)kCVPixelBufferCGImageCompatibilityKey: @YES,
        (NSString *)kCVPixelBufferCGBitmapContextCompatibilityKey: @YES
    };
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:attributes];
    if (![writer startWriting]) {
        [NSFileManager.defaultManager removeItemAtPath:exportPath error:nil];
        errorHandler();
        return;
    }
    [writer startSessionAtSourceTime:kCMTimeZero];
    if (adaptor.pixelBufferPool == NULL) {
        [writer cancelWriting];
        [NSFileManager.defaultManager removeItemAtPath:exportPath error:nil];
        errorHandler();
        return;
    }
    NSTimeInterval totalDuration = 0;
    BOOL failed = NO;
    NSUInteger bufferLimit = MAX(2, MIN(8, 134217728 / ((NSUInteger)size.width * (NSUInteger)size.height * 4)));
    NSDictionary *allocationLimits = @{(NSString *)kCVPixelBufferPoolAllocationThresholdKey: @(bufferLimit)};
    for (NSUInteger index = 0; index < frameCount && !cancelHandler(); index++) {
        @autoreleasepool {
            NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 15;
            while (!input.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting && !cancelHandler() && NSProcessInfo.processInfo.systemUptime < deadline) {
                [NSThread sleepForTimeInterval:0.002];
            }
            if (cancelHandler()) {
                break;
            }
            if (!input.readyForMoreMediaData || writer.status != AVAssetWriterStatusWriting) {
                failed = YES;
                break;
            }
            TGGifConverterFrame *frame = frameProvider(index);
            NSTimeInterval duration = frame.duration;
            if (frame == nil || frame.image == nil || CGImageGetWidth(frame.image) != (size_t)size.width || CGImageGetHeight(frame.image) != (size_t)size.height || !isfinite(duration) || duration < 0 || duration > 655.35) {
                failed = YES;
                break;
            }
            if (duration < 0.011) {
                duration = 0.1;
            }
            if (totalDuration + duration > 3600) {
                failed = YES;
                break;
            }
            deadline = NSProcessInfo.processInfo.systemUptime + 15;
            CVPixelBufferRef buffer = NULL;
            CVReturn status = kCVReturnError;
            while (!cancelHandler() && writer.status == AVAssetWriterStatusWriting && NSProcessInfo.processInfo.systemUptime < deadline) {
                status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, adaptor.pixelBufferPool, (__bridge CFDictionaryRef)allocationLimits, &buffer);
                if (status != kCVReturnWouldExceedAllocationThreshold) {
                    break;
                }
                [NSThread sleepForTimeInterval:0.002];
            }
            if (cancelHandler()) {
                if (buffer != NULL) {
                    CVPixelBufferRelease(buffer);
                }
                break;
            }
            if (status != kCVReturnSuccess || buffer == NULL || ![self drawFrame:frame.image intoBuffer:buffer]) {
                if (buffer != NULL) {
                    CVPixelBufferRelease(buffer);
                }
                failed = YES;
                break;
            }
            BOOL appended = [adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMakeWithSeconds(totalDuration, 600)];
            CVPixelBufferRelease(buffer);
            if (!appended) {
                failed = YES;
                break;
            }
            totalDuration += duration;
        }
    }
    if (!failed && !cancelHandler()) {
        [writer endSessionAtSourceTime:CMTimeMakeWithSeconds(totalDuration, 600)];
        [input markAsFinished];
        dispatch_semaphore_t finished = dispatch_semaphore_create(0);
        [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(finished); }];
        NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 15;
        while (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC)) != 0 && !cancelHandler() && NSProcessInfo.processInfo.systemUptime < deadline) {
        }
        failed = writer.status != AVAssetWriterStatusCompleted;
    }
    if (failed || cancelHandler()) {
        [writer cancelWriting];
        [NSFileManager.defaultManager removeItemAtPath:exportPath error:nil];
        if (!cancelHandler()) {
            errorHandler();
        }
        return;
    }
    completionHandler(exportPath);
}

+ (BOOL)drawFrame:(CGImageRef)image intoBuffer:(CVPixelBufferRef)buffer {
    if (CVPixelBufferLockBaseAddress(buffer, 0) != kCVReturnSuccess) {
        return NO;
    }
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 8, CVPixelBufferGetBytesPerRow(buffer), colorSpace, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(colorSpace);
    if (context == NULL) {
        CVPixelBufferUnlockBaseAddress(buffer, 0);
        return NO;
    }
    CGRect bounds = CGRectMake(0, 0, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer));
    CGContextClearRect(context, bounds);
    CGContextDrawImage(context, bounds, image);
    CGContextRelease(context);
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    return YES;
}

@end
