#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MacSystem : NSObject
+ (NSString *)deviceModelName;
+ (NSArray<NSString *> *)keyboardLanguages;
+ (nullable NSString *)keyboardLanguage;
+ (NSTimeInterval)idleTime;
+ (BOOL)setCaptureExclusion:(CGRect)rect windowNumber:(NSInteger)windowNumber;
@end

@interface MacPreviewTransition : NSObject
- (nullable id)transitionImage;
@end

@interface MacAudioPCMChunk : NSObject
@property (nonatomic, readonly) double sampleRate;
@property (nonatomic, readonly) NSInteger channels;
@property (nonatomic, readonly) NSInteger frameCount;
@property (nonatomic, readonly) NSData *interleavedFloat32PCM;
@end

@interface MacAACEncoderBridge : NSObject
@property (nonatomic, readonly) int64_t primingFrames;
+ (nullable MacAudioPCMChunk *)extractPCMFrom:(id)sampleBuffer;
- (nullable instancetype)initWithInputSampleRate:(double)inputSampleRate
                                   inputChannels:(NSInteger)inputChannels
                                outputSampleRate:(NSInteger)outputSampleRate
                                  outputChannels:(NSInteger)outputChannels
                                         bitRate:(NSInteger)bitRate;
- (nullable NSArray<NSData *> *)encodeInterleavedFloatData:(NSData *)pcmData;
- (nullable NSArray<NSData *> *)finish;
@end

NS_ASSUME_NONNULL_END
