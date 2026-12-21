#ifndef AUDIO_DECODE_NATIVE_H
#define AUDIO_DECODE_NATIVE_H
#include <stddef.h>
#include <stdint.h>
#include <AudioToolbox/AudioToolbox.h>
#include <CoreFoundation/CoreFoundation.h>

CF_ASSUME_NONNULL_BEGIN

OSStatus ADAudioFileOpenData(CFDataRef data, AudioFileTypeID typeHint, AudioFileID _Nullable *_Nonnull file);
OSStatus ADExtAudioFileReadPlanes(ExtAudioFileRef reader, uint32_t channels, uint32_t capacityFrames, float *planes, size_t planesCount, uint32_t *frames, uint32_t *smallestPlaneBytes);

CF_ASSUME_NONNULL_END
#endif
