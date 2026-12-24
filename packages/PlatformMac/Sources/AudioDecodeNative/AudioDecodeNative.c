#include "AudioDecodeNative.h"
#include <stdlib.h>

static OSStatus ADReadData(void *client, SInt64 position, UInt32 requested, void *buffer, UInt32 *actual) {
    CFDataRef data = client;
    CFIndex length = CFDataGetLength(data);
    if (position < 0 || position >= length) {
        *actual = 0;
        return kAudioFileEndOfFileError;
    }
    CFIndex available = length - (CFIndex)position;
    CFIndex count = (CFIndex)requested < available ? (CFIndex)requested : available;
    CFDataGetBytes(data, CFRangeMake((CFIndex)position, count), buffer);
    *actual = (UInt32)count;
    return noErr;
}

static SInt64 ADDataSize(void *client) {
    return CFDataGetLength((CFDataRef)client);
}

OSStatus ADAudioFileOpenData(CFDataRef data, AudioFileTypeID typeHint, AudioFileID *file) {
    *file = NULL;
    return AudioFileOpenWithCallbacks((void *)data, ADReadData, NULL, ADDataSize, NULL, typeHint, file);
}

OSStatus ADExtAudioFileReadPlanes(ExtAudioFileRef reader, uint32_t channels, uint32_t capacityFrames, float *planes, size_t planesCount, uint32_t *frames, uint32_t *smallestPlaneBytes) {
    *frames = 0;
    *smallestPlaneBytes = 0;
    if (channels == 0 || capacityFrames == 0 || capacityFrames > UINT32_MAX / sizeof(float)) return kAudio_ParamError;
    size_t samples;
    if (__builtin_mul_overflow((size_t)channels, (size_t)capacityFrames, &samples) || samples > planesCount) return kAudio_ParamError;
    size_t listBytes = offsetof(AudioBufferList, mBuffers) + sizeof(AudioBuffer) * (size_t)channels;
    AudioBufferList *list = calloc(1, listBytes);
    if (!list) return kAudio_MemFullError;
    list->mNumberBuffers = channels;
    for (uint32_t channel = 0; channel < channels; channel++) {
        list->mBuffers[channel].mNumberChannels = 1;
        list->mBuffers[channel].mDataByteSize = capacityFrames * (uint32_t)sizeof(float);
        list->mBuffers[channel].mData = planes + (size_t)channel * capacityFrames;
    }
    _Alignas(64) UInt32 count = capacityFrames;
    OSStatus status = ExtAudioFileRead(reader, &count, list);
    if (status == noErr) {
        uint32_t smallest = UINT32_MAX;
        for (uint32_t channel = 0; channel < channels; channel++) {
            if (list->mBuffers[channel].mDataByteSize < smallest) smallest = list->mBuffers[channel].mDataByteSize;
        }
        *frames = count;
        *smallestPlaneBytes = smallest;
    }
    free(list);
    return status;
}
