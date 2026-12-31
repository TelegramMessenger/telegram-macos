#ifndef MEDIA_DECODE_SESSION_H
#define MEDIA_DECODE_SESSION_H

#include "MediaDecodeTiming.h"
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

struct AVCodec;
struct AVCodecContext;
struct AVCodecParameters;
struct AVFrame;
struct AVPacket;

typedef struct MDSession MDSession;

enum {
    MDDecodeFrame = 1,
    MDDecodeEnd = 0,
    MDDecodeError = -1,
    MDDecodeBackpressure = -2
};

enum { MDMaximumTracks = 32 };
typedef struct { double start, duration; } MDTrackTime;

typedef struct {
    int32_t width;
    int32_t height;
    int64_t duration;
    int32_t durationTimescale;
    int32_t sampleRate;
    int32_t channels;
    double rotationRadians;
    double sampleAspectRatio;
    double transformA;
    double transformB;
    double transformC;
    double transformD;
    double transformTX;
    double transformTY;
    double frameRate;
    int64_t exportBytes;
    int32_t audioCount;
    MDTrackTime audio[MDMaximumTracks];
} MDMediaInfo;

static inline MDTrackTime MDAudioTime(const MDMediaInfo *info, int32_t index) {
    return index >= 0 && index < info->audioCount && index < MDMaximumTracks ? info->audio[index] : (MDTrackTime){0, 0};
}

typedef struct {
    int32_t planeCount;
    bool alpha;
    bool tenBit;
    bool packed;
    bool fullRange;
} MDFrameLayout;

typedef struct {
    int32_t width;
    int32_t height;
    MDFrameLayout layout;
    const uint8_t *audioBytes;
    int32_t audioByteCount;
    int32_t sampleCount;
    int32_t sampleRate;
    int32_t channels;
    int64_t pts;
    int64_t duration;
    int32_t timescale;
    int32_t colorMatrix;
    int32_t colorPrimaries;
    int32_t transferFunction;
    bool fullRange;
    bool videoRange420;
    bool hardwareAccelerated;
} MDSessionFrame;

typedef enum {
    MDSessionOutputFailed,
    MDSessionOutputReady,
    MDSessionOutputBusy
} MDSessionOutput;

typedef struct {
    const struct AVCodec *(*hardwareAV1Decoder)(void);
    void (*attachHardware)(struct AVCodecContext *context, const struct AVCodec *codec);
    bool (*decodes)(const struct AVCodecParameters *parameters);
    bool (*open)(void *context, const struct AVCodecParameters *parameters);
    int (*send)(void *context, const struct AVPacket *packet);
    int (*receive)(void *context, const struct AVCodecParameters *parameters, struct AVFrame *frame);
    MDSessionOutput (*output)(void *context, const struct AVCodecParameters *parameters, struct AVFrame *frame, MDSessionFrame *output);
} MDSessionPlatform;

typedef struct MDInputSink MDInputSink;
typedef int32_t (*MDInputRead)(void *context, int64_t offset, MDInputSink *sink, int32_t count);
typedef bool (*MDThumbnailReserve)(void *context, int64_t bytes);
typedef bool (*MDWorkingReserve)(void *context, int64_t bytes);

typedef struct {
    bool video;
    bool hardware;
    bool ignoreEditList;
    void *workingContext;
    MDWorkingReserve reserveWorking;
    const MDSessionPlatform *platform;
    void *platformContext;
    int32_t editPixels;
    bool sharedBudget;
#if !defined(__APPLE__)
    bool webMThumbnail;
#endif
} MDSessionOptions;

typedef struct {
    MDMediaTiming timing;
    double duration;
    double width;
    double height;
    double frameRate;
} MDMediaFacts;

bool MDProbeInputTiming(void *context, int64_t size, MDInputRead read, MDMediaTiming *result);
bool MDProbeInput(void *context, int64_t size, MDInputRead read, MDMediaFacts *result, char *title, char *performer, size_t capacity);
int64_t MDProbeArtwork(void *context, int64_t size, MDInputRead read, uint8_t *destination, size_t capacity);

static inline void *MDSessionContext(uintptr_t token) { return (void *)token; }
static inline uintptr_t MDSessionToken(const void *context) { return (uintptr_t)context; }

int32_t MDInputSinkWriteBytes(MDInputSink *sink, const uint8_t *bytes, int64_t length, int64_t offset, int32_t count);
bool MDDecoderLastOpenHadNoTrack(void);
int64_t MDDecoderReservingOutputBytes(void);
bool MDHardwareSharesMemory(void);
bool MDValidDimensions(int width, int height);
bool MDFrameGetLayout(const struct AVFrame *frame, MDFrameLayout *layout);
bool MDFrameWritePlane(const struct AVFrame *frame, int plane, uint8_t *destination, size_t stride, size_t rows);

#if !defined(_WIN32)
MDSession *MDSessionOpenFile(int fd, const MDSessionOptions *options);
#endif
MDSession *MDSessionOpenInput(void *input, int64_t size, MDInputRead read, const MDSessionOptions *options);
MDSession *MDSessionOpenThumbnailInput(void *input, int64_t size, MDInputRead read, MDThumbnailReserve reserve, const MDSessionOptions *options);
MDMediaInfo MDSessionGetInfo(const MDSession *session);
int32_t MDSessionRead(MDSession *session, MDSessionFrame *frame);
bool MDSessionPause(MDSession *session);
bool MDSessionCopyPlane(const MDSession *session, int plane, uint8_t *destination, size_t stride, size_t capacity);
bool MDSessionCopyAudio(const MDSession *session, uint8_t *destination, size_t capacity);
void MDSessionReleaseOutput(MDSession *session);
bool MDSessionSeek(MDSession *session, int64_t value, int32_t timescale);
void MDSessionClose(MDSession *session);

typedef struct MDEncoder MDEncoder;

typedef struct {
    int32_t width;
    int32_t height;
    int32_t frameRate;
    int32_t frameRateBase;
    int32_t keyFrameInterval;
    int32_t timescale;
    int32_t bitRate;
    int32_t threads;
    bool isBT601;
    bool isFullRange;
} MDPictureEncoding;

typedef struct {
    int32_t inputRate;
    int32_t inputChannels;
    int32_t rate;
    int32_t channels;
    int32_t bitRate;
} MDSoundEncoding;

int64_t MDEncoderLeastBytes(int64_t pixels);
int64_t MDEncoderThreadedBytes(int64_t pixels, int64_t budget);
MDEncoder *MDEncoderOpenPictures(const MDPictureEncoding *settings);
MDEncoder *MDEncoderOpenSounds(const MDSoundEncoding *settings);
int32_t MDEncoderHeaderSize(const MDEncoder *encoder);
bool MDEncoderCopyHeader(const MDEncoder *encoder, uint8_t *destination, size_t capacity);
bool MDEncoderWritePicture(MDEncoder *encoder, const uint8_t *planes, int64_t count, int64_t time);
bool MDEncoderWriteSound(MDEncoder *encoder, const uint8_t *samples, int32_t frames);
bool MDEncoderFinish(MDEncoder *encoder);
int32_t MDEncoderRead(MDEncoder *encoder, int64_t *time, bool *isKeyFrame);
bool MDEncoderCopyPacket(const MDEncoder *encoder, uint8_t *destination, size_t capacity);
void MDEncoderClose(MDEncoder *encoder);

#ifdef __cplusplus
}
#endif

#endif
