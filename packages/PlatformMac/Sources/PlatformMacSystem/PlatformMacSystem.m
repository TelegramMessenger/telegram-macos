#import "PlatformMacSystem.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <Carbon/Carbon.h>
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <sys/sysctl.h>

typedef int (*MainConnection)(void);
typedef CGError (*NewRegion)(const CGRect *, void **);
typedef CGError (*SetCaptureExcludeShape)(int, int, void *);
typedef void (*ReleaseRegion)(void *);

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
    NSArray *sources = CFBridgingRelease(TISCreateInputSourceList(NULL, false));
    NSMutableArray<NSString *> *languages = [NSMutableArray array];
    for (id source in sources) {
        NSString *language = sourceLanguage((__bridge TISInputSourceRef)source);
        if (language) [languages addObject:language];
    }
    return languages;
}

+ (NSString *)keyboardLanguage {
    id source = CFBridgingRelease(TISCopyCurrentKeyboardInputSource());
    return sourceLanguage((__bridge TISInputSourceRef)source);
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

@interface MacAudioPCMChunk ()
@property (nonatomic, assign) double sampleRate;
@property (nonatomic, assign) NSInteger channels;
@property (nonatomic, assign) NSInteger frameCount;
@property (nonatomic, strong) NSData *interleavedFloat32PCM;
@end

@implementation MacAudioPCMChunk
@end

@interface MacAACEncoderBridge ()
@property (nonatomic, strong) AVAudioFormat *inputFormat;
@property (nonatomic, strong) AVAudioFormat *aacFormat;
@property (nonatomic, strong) AVAudioConverter *converter;
@property (nonatomic, strong) NSMutableArray<AVAudioPCMBuffer *> *inputQueue;
@property (nonatomic, assign) int64_t primingFrames;
@end

@implementation MacAACEncoderBridge

+ (nullable MacAudioPCMChunk *)extractPCMFrom:(id)sampleBuffer {
    if (!sampleBuffer) return nil;
    CFTypeRef ref = (__bridge CFTypeRef)sampleBuffer;
    if (CFGetTypeID(ref) != CMSampleBufferGetTypeID()) return nil;
    CMSampleBufferRef sb = (CMSampleBufferRef)ref;
    CMFormatDescriptionRef fd = CMSampleBufferGetFormatDescription(sb);
    if (!fd) return nil;
    const AudioStreamBasicDescription *asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd);
    if (!asbd || asbd->mFormatID != kAudioFormatLinearPCM || !isfinite(asbd->mSampleRate) || asbd->mSampleRate <= 0) {
        return nil;
    }
    CMItemCount frames = CMSampleBufferGetNumSamples(sb);
    NSUInteger channels = (NSUInteger)asbd->mChannelsPerFrame;
    if (frames <= 0 || frames > INT32_MAX || channels == 0 || channels > 32) {
        return nil;
    }
    NSUInteger bytesPerFrame = channels * sizeof(float);
    NSUInteger expectedBytes = (NSUInteger)frames * bytesPerFrame;
    if (expectedBytes / bytesPerFrame != (NSUInteger)frames) {
        return nil;
    }
    BOOL isFloat = (asbd->mFormatFlags & kAudioFormatFlagIsFloat) != 0;
    BOOL isBigEndian = (asbd->mFormatFlags & kAudioFormatFlagIsBigEndian) != 0;
    BOOL isNonInterleaved = (asbd->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
    NSData *pcmData = nil;
    if (isFloat && !isBigEndian && !isNonInterleaved && asbd->mBitsPerChannel == 32 && asbd->mBytesPerFrame == bytesPerFrame) {
        CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sb);
        if (!block || CMBlockBufferGetDataLength(block) < expectedBytes) {
            return nil;
        }
        NSMutableData *data = [NSMutableData dataWithLength:expectedBytes];
        if (!data || CMBlockBufferCopyDataBytes(block, 0, expectedBytes, data.mutableBytes) != kCMBlockBufferNoErr) {
            return nil;
        }
        pcmData = data;
    } else {
        AVAudioFormat *sourceFormat = [[AVAudioFormat alloc] initWithCMAudioFormatDescription:fd];
        if (!sourceFormat) return nil;
        AVAudioPCMBuffer *sourceBuffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:sourceFormat
                                                                       frameCapacity:(AVAudioFrameCount)frames];
        if (!sourceBuffer) return nil;
        sourceBuffer.frameLength = (AVAudioFrameCount)frames;
        if (CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, 0, (int32_t)frames, sourceBuffer.mutableAudioBufferList) != noErr) {
            return nil;
        }
        AVAudioFormat *targetFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                                       sampleRate:asbd->mSampleRate
                                                                         channels:(AVAudioChannelCount)channels
                                                                      interleaved:YES];
        if (!targetFormat) return nil;
        AVAudioConverter *converter = [[AVAudioConverter alloc] initFromFormat:sourceFormat toFormat:targetFormat];
        if (!converter) return nil;
        AVAudioPCMBuffer *targetBuffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:targetFormat
                                                                       frameCapacity:(AVAudioFrameCount)frames];
        if (!targetBuffer || !targetBuffer.floatChannelData || !targetBuffer.floatChannelData[0]) return nil;
        __block BOOL provided = NO;
        NSError *error = nil;
        AVAudioConverterOutputStatus status = [converter convertToBuffer:targetBuffer error:&error withInputFromBlock:^AVAudioBuffer * _Nullable(AVAudioPacketCount inNumberOfPackets, AVAudioConverterInputStatus *outStatus) {
            (void)inNumberOfPackets;
            if (!provided) {
                provided = YES;
                *outStatus = AVAudioConverterInputStatus_HaveData;
                return sourceBuffer;
            }
            *outStatus = AVAudioConverterInputStatus_EndOfStream;
            return nil;
        }];
        if (status == AVAudioConverterOutputStatus_Error || error != nil || targetBuffer.frameLength == 0) {
            return nil;
        }
        NSUInteger outBytes = (NSUInteger)targetBuffer.frameLength * bytesPerFrame;
        pcmData = [NSData dataWithBytes:targetBuffer.floatChannelData[0] length:outBytes];
        frames = (CMItemCount)targetBuffer.frameLength;
    }
    MacAudioPCMChunk *chunk = [[MacAudioPCMChunk alloc] init];
    chunk.sampleRate = asbd->mSampleRate;
    chunk.channels = (NSInteger)channels;
    chunk.frameCount = (NSInteger)frames;
    chunk.interleavedFloat32PCM = pcmData;
    return chunk;
}

- (nullable instancetype)initWithInputSampleRate:(double)inputSampleRate
                                   inputChannels:(NSInteger)inputChannels
                                outputSampleRate:(NSInteger)outputSampleRate
                                  outputChannels:(NSInteger)outputChannels
                                         bitRate:(NSInteger)bitRate {
    self = [super init];
    if (!self) return nil;
    if (!isfinite(inputSampleRate) || inputSampleRate <= 0 ||
        inputChannels <= 0 || inputChannels > 32 ||
        outputSampleRate <= 0 || outputChannels <= 0 || outputChannels > 32 ||
        bitRate <= 0) {
        return nil;
    }
    AVAudioFormat *inputFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                                  sampleRate:inputSampleRate
                                                                    channels:(AVAudioChannelCount)inputChannels
                                                                 interleaved:YES];
    if (!inputFormat) return nil;
    AudioStreamBasicDescription description = {0};
    description.mSampleRate = (Float64)outputSampleRate;
    description.mFormatID = kAudioFormatMPEG4AAC;
    description.mFramesPerPacket = 1024;
    description.mChannelsPerFrame = (UInt32)outputChannels;
    AVAudioFormat *aacFormat = [[AVAudioFormat alloc] initWithStreamDescription:&description];
    if (!aacFormat) return nil;
    AVAudioConverter *converter = [[AVAudioConverter alloc] initFromFormat:inputFormat toFormat:aacFormat];
    if (!converter) return nil;
    converter.bitRate = bitRate;
    int64_t leadingFrames = (int64_t)converter.primeInfo.leadingFrames;
    _inputFormat = inputFormat;
    _aacFormat = aacFormat;
    _converter = converter;
    _inputQueue = [NSMutableArray array];
    _primingFrames = leadingFrames > 0 ? leadingFrames : 2112;
    return self;
}

- (nullable NSArray<NSData *> *)encodeInterleavedFloatData:(NSData *)pcmData {
    NSUInteger channels = (NSUInteger)self.inputFormat.channelCount;
    NSUInteger bytesPerFrame = channels * sizeof(float);
    NSUInteger byteLength = pcmData.length;
    if (channels == 0 || byteLength == 0 || (byteLength % bytesPerFrame) != 0) {
        return nil;
    }
    NSUInteger frameCount = byteLength / bytesPerFrame;
    if (frameCount == 0 || frameCount > UINT32_MAX) {
        return nil;
    }
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:self.inputFormat
                                                             frameCapacity:(AVAudioFrameCount)frameCount];
    if (!buffer || !buffer.floatChannelData || !buffer.floatChannelData[0]) {
        return nil;
    }
    memcpy(buffer.floatChannelData[0], pcmData.bytes, byteLength);
    buffer.frameLength = (AVAudioFrameCount)frameCount;
    [self.inputQueue addObject:buffer];
    return [self drainFinal:NO];
}

- (nullable NSArray<NSData *> *)finish {
    return [self drainFinal:YES];
}

- (nullable NSArray<NSData *> *)drainFinal:(BOOL)final {
    NSInteger maximumPacketSize = MAX(self.converter.maximumOutputPacketSize, 2048);
    NSMutableArray<NSData *> *packets = [NSMutableArray array];
    while (YES) {
        AVAudioCompressedBuffer *output = [[AVAudioCompressedBuffer alloc] initWithFormat:self.aacFormat
                                                                           packetCapacity:32
                                                                        maximumPacketSize:maximumPacketSize];
        NSError *error = nil;
        AVAudioConverterOutputStatus result = [self.converter convertToBuffer:output error:&error withInputFromBlock:^AVAudioBuffer * _Nullable(AVAudioPacketCount inNumberOfPackets, AVAudioConverterInputStatus *outStatus) {
            (void)inNumberOfPackets;
            if (self.inputQueue.count > 0) {
                AVAudioPCMBuffer *next = self.inputQueue.firstObject;
                [self.inputQueue removeObjectAtIndex:0];
                *outStatus = AVAudioConverterInputStatus_HaveData;
                return next;
            }
            *outStatus = final ? AVAudioConverterInputStatus_EndOfStream : AVAudioConverterInputStatus_NoDataNow;
            return nil;
        }];
        if (output.packetCount > 0 && output.packetDescriptions != NULL && output.data != NULL) {
            uint64_t totalBytes = (uint64_t)output.byteLength;
            const uint8_t *base = (const uint8_t *)output.data;
            for (AVAudioPacketCount index = 0; index < output.packetCount; index++) {
                AudioStreamPacketDescription desc = output.packetDescriptions[index];
                if (desc.mStartOffset < 0) continue;
                uint64_t start = (uint64_t)desc.mStartOffset;
                uint64_t size = (uint64_t)desc.mDataByteSize;
                if (start > totalBytes || size > totalBytes - start) continue;
                [packets addObject:[NSData dataWithBytes:base + start length:(NSUInteger)size]];
            }
        }
        if (result == AVAudioConverterOutputStatus_HaveData) {
            if (output.packetCount == 0) return packets;
        } else if (result == AVAudioConverterOutputStatus_InputRanDry || result == AVAudioConverterOutputStatus_EndOfStream) {
            return packets;
        } else if (result == AVAudioConverterOutputStatus_Error) {
            return nil;
        } else {
            return packets;
        }
    }
}

@end
