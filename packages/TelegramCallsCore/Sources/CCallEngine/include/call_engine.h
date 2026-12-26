#ifndef CALL_ENGINE_H
#define CALL_ENGINE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __APPLE__
#include <CoreVideo/CVPixelBuffer.h>
#endif

#ifdef __clang__
#define CALL_ENGINE_CLOSED __attribute__((enum_extensibility(closed)))
#else
#define CALL_ENGINE_CLOSED
#define _Nonnull
#define _Nullable
#endif

#if !defined(CALL_ENGINE_BUILD)
#define CALL_ENGINE_API
#elif defined(_WIN32)
#define CALL_ENGINE_API __declspec(dllexport)
#else
#define CALL_ENGINE_API __attribute__((visibility("default")))
#endif

#define CALL_ENGINE_ENUM(name) \
    enum CALL_ENGINE_CLOSED name : int32_t; \
    typedef enum name name; \
    enum name : int32_t

#ifdef __cplusplus
extern "C" {
#endif

typedef uint64_t CallEngineID;

CALL_ENGINE_ENUM(CallEngineText) {
    CallEngineTextVersion,
    CallEngineTextCustomParameters,
    CallEngineTextLogPath,
    CallEngineTextStatisticsPath,
    CallEngineTextAudioInput,
    CallEngineTextAudioOutput
};

CALL_ENGINE_ENUM(CallEngineAudio) {
    CallEngineAudioSystem,
    CallEngineAudioExternal
};

typedef struct {
    int32_t maxLayer;
    CallEngineAudio audio;
    bool isAudioProcessed;
    bool isOutgoing;
    bool allowsP2P;
} CallEngineOptions;

typedef struct {
    uint8_t reflector;
    uint16_t port;
    bool isTurn;
} CallEngineServer;

CALL_ENGINE_ENUM(CallEngineEventKind) {
    CallEngineEventConnecting,
    CallEngineEventConnected,
    CallEngineEventReconnecting,
    CallEngineEventFailed,
    CallEngineEventSignalBars,
    CallEngineEventAudioLevel,
    CallEngineEventRemoteMedia,
    CallEngineEventRemoteBattery,
    CallEngineEventRemoteAspect,
    CallEngineEventSignaling,
    CallEngineEventStopped,
    CallEngineEventJoinPayload,
    CallEngineEventVoices,
    CallEngineEventUnknownVoices,
    CallEngineEventCaptureFailed,
    CallEngineEventCapturePaused
};

CALL_ENGINE_ENUM(CallEngineVideoActivity) {
    CallEngineVideoInactive,
    CallEngineVideoPaused,
    CallEngineVideoActive
};

typedef struct {
    uint32_t source;
    float level;
    bool isSpeaking;
} CallEngineVoice;

typedef struct {
    CallEngineEventKind kind;
    CallEngineVideoActivity video;
    int32_t bars;
    float value;
    bool flag;
    uint32_t source;
    int64_t request;
    size_t byteCount;
    size_t voiceCount;
    int64_t sentWifi;
    int64_t receivedWifi;
    int64_t sentCellular;
    int64_t receivedCellular;
} CallEngineEvent;

typedef struct {
    int32_t width;
    int32_t height;
    int32_t turns;
    int32_t deviceTurns;
    bool isMirroredHorizontally;
    bool isMirroredVertically;
    bool isNative;
    int32_t strideY;
    int32_t strideU;
    int32_t strideV;
} CallEngineFrameInfo;

typedef struct {
    uint32_t source;
    int32_t sampleRate;
    size_t byteCount;
} CallEngineSamples;

typedef struct {
    int64_t user;
    int64_t key;
    uint32_t source;
} CallEngineMember;

CALL_ENGINE_ENUM(CallEngineConferenceData) {
    CallEngineConferenceFirstBlock,
    CallEngineConferenceJoinBlock,
    CallEngineConferenceOutgoing,
    CallEngineConferenceEmoji
};

CALL_ENGINE_ENUM(CallEngineQuality) {
    CallEngineQualityThumbnail,
    CallEngineQualityMedium,
    CallEngineQualityFull
};

typedef struct {
    int64_t user;
    uint32_t source;
    CallEngineQuality smallest;
    CallEngineQuality largest;
} CallEngineChannel;

CALL_ENGINE_ENUM(CallEngineGroupVideo) {
    CallEngineGroupVideoNone,
    CallEngineGroupVideoCamera,
    CallEngineGroupVideoScreen
};

typedef struct {
    CallEngineID conference;
    CallEngineGroupVideo video;
    CallEngineAudio audio;
    int32_t dredLossPercent;
    bool isAudioProcessed;
    bool isConference;
    bool isEncrypted;
    bool isListener;
    bool receivesDred;
    bool usesReferenceEngine;
    bool prefersVP8;
} CallEngineGroupOptions;

CALL_ENGINE_ENUM(CallEngineCodec) {
    CallEngineCodecH264 = 1,
    CallEngineCodecHEVC,
    CallEngineCodecVP8,
    CallEngineCodecVP9,
    CallEngineCodecAV1
};

typedef struct {
    CallEngineCodec codec;
    int32_t width;
    int32_t height;
    int32_t rotation;
} CallEngineFilm;

CALL_ENGINE_ENUM(CallEngineDecoderStep) {
    CallEngineDecoderOpen,
    CallEngineDecoderAsk,
    CallEngineDecoderClose
};

CALL_ENGINE_ENUM(CallEngineDecoderKind) {
    CallEngineDecoderAudio = 1,
    CallEngineDecoderVideo
};

typedef struct {
    CallEngineDecoderStep step;
    CallEngineDecoderKind kind;
    size_t byteCount;
} CallEngineDecoderMessage;

CALL_ENGINE_API void call_engine_set_wake(void (*_Nonnull wake)(CallEngineID));
CALL_ENGINE_API void call_engine_set_log(void (*_Nonnull log)(const char *_Nonnull));
CALL_ENGINE_API void call_engine_prepare_to_quit(void);

CALL_ENGINE_API void call_engine_decode_here(void);
CALL_ENGINE_API bool call_engine_next_decoder_message(CallEngineID decoder, CallEngineDecoderMessage *_Nonnull message);
CALL_ENGINE_API size_t call_engine_decoder_message_bytes(CallEngineID decoder, uint8_t *_Nonnull bytes, size_t capacity);
CALL_ENGINE_API void call_engine_decoder_answer(CallEngineID decoder, const uint8_t *_Nonnull bytes, size_t count);
CALL_ENGINE_API void call_engine_decoder_ended(CallEngineID decoder);

CALL_ENGINE_API size_t call_engine_version_count(void);
CALL_ENGINE_API const char *_Nonnull call_engine_version(size_t index);

CALL_ENGINE_API CallEngineID call_engine_call(CallEngineOptions options);
CALL_ENGINE_API void call_engine_set_text(CallEngineID call, CallEngineText text, const char *_Nonnull value);
CALL_ENGINE_API bool call_engine_set_key(CallEngineID call, const uint8_t *_Nonnull bytes, size_t count);
CALL_ENGINE_API void call_engine_set_opus_weights(CallEngineID call, const uint8_t *_Nonnull bytes, size_t count);
CALL_ENGINE_API void call_engine_add_server(CallEngineID call, CallEngineServer server, const char *_Nonnull host, const char *_Nonnull login, const char *_Nonnull password);
CALL_ENGINE_API void call_engine_set_proxy(CallEngineID call, const char *_Nonnull host, uint16_t port, const char *_Nonnull login, const char *_Nonnull password);
CALL_ENGINE_API bool call_engine_start(CallEngineID call, CallEngineID capturer);
CALL_ENGINE_API void call_engine_stop(CallEngineID call);
CALL_ENGINE_API void call_engine_close(CallEngineID object);

CALL_ENGINE_API bool call_engine_next_event(CallEngineID source, CallEngineEvent *_Nonnull event);
CALL_ENGINE_API size_t call_engine_event_bytes(CallEngineID call, uint8_t *_Nonnull bytes, size_t capacity);
CALL_ENGINE_API size_t call_engine_event_voices(CallEngineID call, CallEngineVoice *_Nonnull voices, size_t capacity);
CALL_ENGINE_API void call_engine_receive_signaling(CallEngineID call, const uint8_t *_Nonnull bytes, size_t count);
CALL_ENGINE_API void call_engine_set_muted(CallEngineID call, bool isMuted);
CALL_ENGINE_API void call_engine_set_capturer(CallEngineID call, CallEngineID capturer);

CALL_ENGINE_API void call_engine_tap_audio(CallEngineID call, bool isEnabled);
CALL_ENGINE_API CallEngineSamples call_engine_next_tapped(CallEngineID call, uint8_t *_Nonnull bytes, size_t capacity);
CALL_ENGINE_API void call_engine_push_captured(CallEngineID call, const int16_t *_Nonnull samples, size_t count);
CALL_ENGINE_API size_t call_engine_pull_played(CallEngineID call, int16_t *_Nonnull samples, size_t capacity);

CALL_ENGINE_API int64_t call_engine_make_key(void);
CALL_ENGINE_API size_t call_engine_public_key(int64_t key, uint8_t *_Nonnull bytes, size_t capacity);
CALL_ENGINE_API CallEngineID call_engine_conference(int64_t key, int64_t user);
CALL_ENGINE_API bool call_engine_conference_apply(CallEngineID conference, const uint8_t *_Nonnull block, size_t count, bool isBroadcast);
CALL_ENGINE_API size_t call_engine_conference_members(CallEngineID conference, CallEngineMember *_Nonnull members, size_t capacity);
CALL_ENGINE_API size_t call_engine_conference_make(CallEngineID conference, CallEngineConferenceData kind, const uint8_t *_Nonnull block, size_t count);
CALL_ENGINE_API size_t call_engine_conference_make_removal(CallEngineID conference, const int64_t *_Nonnull users, size_t count);
CALL_ENGINE_API size_t call_engine_conference_encrypt(CallEngineID conference, int32_t channel, const uint8_t *_Nonnull message, size_t count, size_t plainPrefix);
CALL_ENGINE_API size_t call_engine_conference_decrypt(CallEngineID conference, int64_t user, const uint8_t *_Nonnull message, size_t count);
CALL_ENGINE_API size_t call_engine_copy_made(uint8_t *_Nonnull bytes, size_t capacity);

CALL_ENGINE_API CallEngineID call_engine_group(CallEngineGroupOptions options);
CALL_ENGINE_API void call_engine_group_set_connected(CallEngineID group, bool isConnected);
CALL_ENGINE_API void call_engine_group_request_join(CallEngineID group);
CALL_ENGINE_API void call_engine_group_join(CallEngineID group, const char *_Nonnull response);
CALL_ENGINE_API void call_engine_group_identify(CallEngineID group, int64_t request, const CallEngineMember *_Nonnull members, size_t count);
CALL_ENGINE_API void call_engine_group_remove(CallEngineID group, const uint32_t *_Nonnull sources, size_t count);
CALL_ENGINE_API void call_engine_group_set_volume(CallEngineID group, uint32_t source, double volume);
CALL_ENGINE_API void call_engine_group_set_noise_suppression(CallEngineID group, bool isEnabled);
CALL_ENGINE_API void call_engine_group_add_channel(CallEngineID group, CallEngineChannel channel, const char *_Nonnull endpoint);
CALL_ENGINE_API void call_engine_group_add_channel_sources(CallEngineID group, const char *_Nonnull semantics, const uint32_t *_Nonnull sources, size_t count);
CALL_ENGINE_API void call_engine_group_request_channels(CallEngineID group);

CALL_ENGINE_API double call_engine_broadcast_now(void);
CALL_ENGINE_API void call_engine_broadcast_set_playing(CallEngineID group, bool isPlaying);
CALL_ENGINE_API void call_engine_broadcast_add_voice(CallEngineID group, uint32_t source, size_t start, const uint8_t *_Nonnull samples, size_t byteCount);
CALL_ENGINE_API void call_engine_broadcast_add_sound(CallEngineID group, int64_t timestamp);
CALL_ENGINE_API void call_engine_broadcast_add_frame(CallEngineID group, int64_t microseconds, bool isKey, const uint8_t *_Nonnull bytes, size_t count);
CALL_ENGINE_API void call_engine_broadcast_add_film(CallEngineID group, const char *_Nonnull endpoint, int64_t timestamp, CallEngineFilm film);
CALL_ENGINE_API void call_engine_broadcast_play(CallEngineID group, int64_t timestamp, double time, int32_t offset);

CALL_ENGINE_API CallEngineID call_engine_capturer(const char *_Nonnull device);
CALL_ENGINE_API void call_engine_switch_camera(CallEngineID capturer, const char *_Nonnull device);

CALL_ENGINE_API CallEngineID call_engine_video(CallEngineID source, const char *_Nonnull endpoint);
CALL_ENGINE_API bool call_engine_next_frame(CallEngineID video, CallEngineFrameInfo *_Nonnull info);
CALL_ENGINE_API size_t call_engine_copy_plane(CallEngineID video, int32_t plane, uint8_t *_Nonnull bytes, size_t capacity);
#ifdef __APPLE__
CALL_ENGINE_API CF_RETURNS_RETAINED CFDataRef _Nullable call_engine_plane(CallEngineID video, int32_t plane);
CALL_ENGINE_API CF_RETURNS_RETAINED CVPixelBufferRef _Nullable call_engine_pixels(CallEngineID video);
#endif

#ifdef __cplusplus
}
#endif

#endif
