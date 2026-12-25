#ifndef MEDIA_DECODE_TIMING_H
#define MEDIA_DECODE_TIMING_H
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    bool hasAudio;
    double audioStart;
    double audioDuration;
    bool hasVideo;
    double videoStart;
    double videoDuration;
    int32_t videoCodec;
} MDMediaTiming;

#ifdef __cplusplus
extern "C" {
#endif
#if !defined(_WIN32)
bool MDProbeTiming(int fd, MDMediaTiming *result);
#endif
#ifdef __cplusplus
}
#endif
#endif
