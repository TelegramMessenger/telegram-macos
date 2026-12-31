#include "MediaDecodeHardware.h"
#include "MediaDecodeInput.h"
#include <errno.h>
#include <limits.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#if !defined(_WIN32)
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/audio_fifo.h>
#include <libavutil/avstring.h>
#include <libavutil/cpu.h>
#include <libavutil/display.h>
#include <libavutil/imgutils.h>
#include <libavutil/pixdesc.h>
#include <libswresample/swresample.h>

struct MDInputSink {
    uint8_t *bytes;
    int32_t capacity;
    int32_t written;
};

int32_t MDInputSinkWriteBytes(MDInputSink *sink, const uint8_t *bytes, int64_t length, int64_t offset, int32_t count) {
    if (!sink || sink->written != 0 || offset < 0 || count < 0 || count > sink->capacity || offset > length || count > length - offset) return -1;
    if (count > 0) memcpy(sink->bytes, bytes + offset, (size_t)count);
    sink->written = count;
    return count;
}

#if !defined(_WIN32)
int MDFileReadBytes(int fd, int64_t offset, uint8_t *bytes, int count) {
    ssize_t result;
    do { result = pread(fd, bytes, count, offset); } while (result < 0 && errno == EINTR);
    return result < 0 ? AVERROR(errno) : (int)result;
}
#endif

int32_t MDInputReadBytes(MDInputRead read, void *context, int64_t offset, uint8_t *bytes, int32_t count) {
    MDInputSink sink = { bytes, count, 0 };
    int32_t result = read(context, offset, &sink, count);
    if (result < 0) return result;
    return result <= sink.written ? result : -1;
}

bool MDInputOptions(AVDictionary **options, bool webM) {
    if (av_dict_set(options, "protocol_whitelist", "", 0) < 0) return false;
#if !defined(__APPLE__)
    if (av_dict_set(options, "format_whitelist", webM ? "matroska" : "aac,mov,m4v,mp3,ogg,flac,wav,aiff,matroska,mpegts", 0) < 0 ||
        av_dict_set(options, "codec_whitelist", "mjpeg,mjpegb,prores,mpeg4,h264,libvpx-vp9,vp9,hevc,libopus,opus,mp3,mp3float,aac,flac,alac,pcm_s16le,pcm_s24le,pcm_f32le,gsm_ms,vorbis,libdav1d,av1", 0) < 0) {
        av_dict_free(options);
        return false;
    }
#else
    (void)webM;
#endif
    return true;
}

#include "MediaDecodeThumbnailInput.h"

static _Thread_local bool MDMissingTrack;
bool MDDecoderLastOpenHadNoTrack(void) { return MDMissingTrack; }
static _Thread_local int64_t MDReservingOutputBytes;
int64_t MDDecoderReservingOutputBytes(void) { return MDReservingOutputBytes; }

enum { MDOutputHeadroomSurfaces = 6, MDEditedHeadroomSurfaces = 3, MDWrittenHeadroomSurfaces = 2 };
enum { MDLongestOpusPacket = 120 * AV_TIME_BASE / 1000 };
enum { MDMaximumDecoderThreads = 4, MDSmallPicturePixels = 1280 * 720, MDThreadedFilmBytes = 390 << 20, MDLargePicturesHeld = 8, MDLargePicturePixels = 6684672 };
enum { MDMaximumInputReadBytes = 512 * 1024 };
enum { MDSkippedPacketsPerRead = 4096, MDSkippedFramePixels = 1 << 21, MDSkippedPixelsPerRead = 16 * MDSkippedFramePixels, MDReorderedPictures = 17, MDAnyPosition = -1 };

struct MDSession {
    int fd;
    MDThumbnailInput *thumbnailInput;
    bool thumbnailPacketSent;
    void *inputContext;
    MDInputRead inputRead;
    int64_t size;
    int64_t offset;
    AVFormatContext *format;
    AVIOContext *io;
    AVCodecContext *codec;
    AVPacket *packet;
    AVFrame *frame;
    AVFrame *outputFrame;
    SwrContext *resampler;
    AVChannelLayout resamplerLayout;
    int resamplerRate;
    int resamplerFormat;
    uint8_t *audio;
    int audioCapacity;
    int audioByteCount;
    int64_t nextAudioTimestamp;
    int64_t nextOutputSample;
    int64_t target;
    AVRational targetUnit;
    bool checksSeek;
    int stream;
    bool video;
    bool draining;
    bool failed;
    bool pendingFrame;
    MDMediaInfo info;
    void *workingContext;
    MDWorkingReserve reserveWorking;
    int64_t softwareWorkingBytes;
    int64_t outputHeadroomBytes;
    bool workingHardware;
    bool decodesAlpha;
    int threads;
    int threadLimit;
    atomic_int pictures;
    atomic_bool lacksPictures;
    bool keepsMany;
    bool isEdited;
    bool sharedBudget;
    enum AVPixelFormat convertedFormat;
    int64_t resume;
    int64_t resumePosition;
    const MDSessionPlatform *platform;
    void *platformContext;
    bool platformDecodes;
    bool usesCard;
    int timesOffCard;
    int64_t shown;
    int64_t shownPosition;
    bool resumeAfterShown;
};

bool MDValidDimensions(int width, int height) {
    return width > 0 && height > 0 && width <= 8192 && height <= 8192 && (int64_t)width * height <= 16777216;
}

static int read_bytes(void *opaque, uint8_t *buffer, int count) {
    MDSession *session = opaque;
    if (count <= 0 || session->offset < 0 || session->offset >= session->size) return AVERROR_EOF;
    if (count > session->size - session->offset) count = (int)(session->size - session->offset);
    int result;
#if !defined(_WIN32)
    if (!session->inputRead) {
        result = MDFileReadBytes(session->fd, session->offset, buffer, count);
        if (result < 0) return result;
    } else
#endif
    {
        count = FFMIN(count, MDMaximumInputReadBytes);
        result = MDInputReadBytes(session->inputRead, session->inputContext, session->offset, buffer, count);
        if (result < 0 || result > count) return AVERROR(EIO);
    }
    if (result == 0) return AVERROR_EOF;
    session->offset += result;
    return result;
}

static int64_t seek_bytes(void *opaque, int64_t offset, int whence) {
    MDSession *session = opaque;
    if (whence == AVSEEK_SIZE) return session->size;
    whence &= ~AVSEEK_FORCE;
    int64_t base;
    if (whence == SEEK_SET) base = 0;
    else if (whence == SEEK_CUR) base = session->offset;
    else if (whence == SEEK_END) base = session->size;
    else return AVERROR(EINVAL);
    int64_t result;
    if (__builtin_add_overflow(base, offset, &result) || result < 0 || result > session->size) return AVERROR(EINVAL);
    session->offset = result;
    return result;
}

static int refuse_nested_io(AVFormatContext *format, AVIOContext **io, const char *url, int flags, AVDictionary **options) {
    (void)format;
    (void)io;
    (void)url;
    (void)flags;
    (void)options;
    return AVERROR(EPERM);
}

static const AVCodec *select_decoder(enum AVCodecID id, const MDSessionPlatform *hardware) {
    if (id == AV_CODEC_ID_AV1) {
        const AVCodec *native = hardware ? hardware->hardwareAV1Decoder() : NULL;
        return native ? native : avcodec_find_decoder_by_name("libdav1d");
    }
    const AVCodec *transparent = id == AV_CODEC_ID_VP9 ? avcodec_find_decoder_by_name("libvpx-vp9") : NULL;
    return transparent ? transparent : avcodec_find_decoder(id);
}

static bool hardware_frame(const AVFrame *frame) {
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(frame->format);
    return format && (format->flags & AV_PIX_FMT_FLAG_HWACCEL);
}

static void close_decoder(MDSession *session) {
    bool wasOnCard = session->codec && session->codec->hw_device_ctx;
    avcodec_free_context(&session->codec);
    if (wasOnCard) MDHardwareFlush();
}

void MDSessionClose(MDSession *session) {
    if (!session) return;
    swr_free(&session->resampler);
    av_channel_layout_uninit(&session->resamplerLayout);
    av_free(session->audio);
    av_frame_free(&session->outputFrame);
    av_frame_free(&session->frame);
    av_packet_free(&session->packet);
    close_decoder(session);
    avformat_close_input(&session->format);
    if (session->io) av_freep(&session->io->buffer);
    avio_context_free(&session->io);
#if !defined(_WIN32)
    if (session->fd >= 0) close(session->fd);
#endif
    thumbnail_input_free(session->thumbnailInput);
    free(session);
}

typedef struct {
    int64_t software;
    int64_t hardware;
    int64_t output;
} MDWorkingEstimate;

static bool is_large(const AVCodecParameters *parameters) {
    const int64_t pixels = (int64_t)parameters->width * parameters->height;
    return pixels > MDLargePicturePixels && pixels <= 9437184;
}

static int64_t output_bytes(const MDSession *session, const AVCodecParameters *parameters) {
    int64_t rowBytes = (parameters->width + 255) & ~255;
    int64_t rows = (parameters->height + 63) & ~63;
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(parameters->format);
    int64_t bytes = rowBytes * rows * 5 / 2;
    if (session->platform && format && format->comp[0].depth > 8) bytes = rowBytes * rows * 3;
    else if (session->isEdited && (parameters->codec_id == AV_CODEC_ID_AV1 ||
        (parameters->codec_id == AV_CODEC_ID_VP9 && !session->decodesAlpha && (!format || !(format->flags & AV_PIX_FMT_FLAG_ALPHA))))) bytes = rowBytes * rows * 3 / 2;
    else if (format && !(format->flags & AV_PIX_FMT_FLAG_ALPHA) && parameters->codec_id != AV_CODEC_ID_VP9) bytes = rowBytes * rows * 3 / 2;
    int surfaces = session->threads > 1 ? MDEditedHeadroomSurfaces : MDWrittenHeadroomSurfaces;
    bool singleReader = session->sharedBudget && !session->platform && session->threads == 1;
    return ((session->isEdited || singleReader) && is_large(parameters) ? surfaces : MDOutputHeadroomSurfaces) * (bytes + 16384);
}

static bool is_large_hevc(const AVCodecParameters *parameters) {
    const int64_t largest = 8912896, pixels = (int64_t)parameters->width * parameters->height;
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(parameters->format);
    return parameters->codec_id == AV_CODEC_ID_HEVC && parameters->level >= 150 && parameters->level <= 156 && pixels > MDLargePicturePixels && pixels <= largest && format && format->comp[0].depth > 8;
}

static bool limits_pictures(const MDSession *session, const AVStream *stream) {
    const AVCodecParameters *parameters = stream->codecpar;
    int64_t pixels = (int64_t)parameters->width * parameters->height;
    bool shared = session->sharedBudget && pixels <= MDLargePicturePixels && avformat_index_get_entries_count(stream) > 0;
    bool bounded = stream->nb_frames > 0 && pixels > MDSmallPicturePixels && (shared || stream->nb_frames <= MDLargePicturesHeld);
    return !session->platform && !session->keepsMany && (bounded || (session->isEdited && is_large(parameters))) &&
        (parameters->codec_id == AV_CODEC_ID_H264 || parameters->codec_id == AV_CODEC_ID_HEVC) &&
        (parameters->format == AV_PIX_FMT_YUV420P || parameters->format == AV_PIX_FMT_YUVJ420P);
}

static bool needs_many(MDSession *session, const AVStream *stream) {
    return atomic_load(&session->lacksPictures) && limits_pictures(session, stream);
}

static int frames_held(const MDSession *session, const AVCodecParameters *parameters) {
    if (parameters->codec_id == AV_CODEC_ID_VP9) return session->decodesAlpha ? 0 : 11;
    if (is_large_hevc(parameters)) return MDLargePicturesHeld;
    const AVCodecDescriptor *descriptor = avcodec_descriptor_get(parameters->codec_id);
    return descriptor && (descriptor->props & AV_CODEC_PROP_INTRA_ONLY) ? 3 : 0;
}

static int thread_limit(const AVCodecParameters *parameters, const MDSessionOptions *options) {
#if !defined(__APPLE__)
    if (options->video && !options->webMThumbnail && (int64_t)parameters->width * parameters->height > MDSmallPicturePixels) {
        switch (parameters->codec_id) {
            case AV_CODEC_ID_H264: case AV_CODEC_ID_HEVC: case AV_CODEC_ID_VP9: case AV_CODEC_ID_AV1: return av_clip(av_cpu_count(), 1, options->editPixels > MDLargePicturePixels && is_large(parameters) ? 1 : MDMaximumDecoderThreads);
            default: break;
        }
    }
#endif
    return 1;
}

static int64_t thread_bytes(const MDSession *session, enum AVCodecID codec, int64_t pixels, const AVPixFmtDescriptor *format) {
    if (session->threads < 2 || codec == AV_CODEC_ID_VP9) return 0;
    if (codec == AV_CODEC_ID_AV1) return pixels * 18;
    return (session->threads - 1) * pixels * (format && format->comp[0].depth > 8 ? 5 : 4);
}

static int64_t av1_edit_bytes(int64_t borderedPixels) {
    const int references = 8, current = 1, grain = 1;
    return borderedPixels * ((references + current + grain) * 3 / 2 + 12);
}

static MDWorkingEstimate working_estimate(const MDSession *session, const AVStream *stream) {
    if (!session->video) return (MDWorkingEstimate){ 8 * 1024 * 1024, 8 * 1024 * 1024, 0 };
    int padding = stream->codecpar->codec_id == AV_CODEC_ID_MPEG4 ? 128 : 0;
    int64_t alignedWidth = ((stream->codecpar->width + 63) & ~63) + padding;
    int64_t alignedHeight = ((stream->codecpar->height + 63) & ~63) + padding;
    int64_t pixels = alignedWidth * alignedHeight;
    int64_t borderedPixels = (alignedWidth + 64) * (alignedHeight + 64);
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(session->convertedFormat ? session->convertedFormat : stream->codecpar->format);
    int64_t frameBytes = pixels * 32;
    if (stream->codecpar->codec_id == AV_CODEC_ID_VP9) frameBytes = borderedPixels * 9 * 3;
    if (stream->codecpar->codec_id == AV_CODEC_ID_AV1 && stream->codecpar->format == AV_PIX_FMT_YUV420P &&
        session->isEdited && is_large(stream->codecpar) && session->threads == 1) {
        frameBytes = av1_edit_bytes(borderedPixels);
    }
    if (limits_pictures(session, stream)) frameBytes = borderedPixels * (MDLargePicturesHeld * 3 / 2 + 6);
    bool wideChroma = format && (format->log2_chroma_w == 0 || format->log2_chroma_h == 0);
    bool converts = session->convertedFormat || (!session->platform && format && (format->comp[0].depth > 10 || wideChroma));
    if (converts || wideChroma || (format && format->comp[0].depth > 8) || (stream->codecpar->codec_id == AV_CODEC_ID_VP9 && stream->codecpar->profile > 0)) {
        int frames = session->platform || !format ? 0 : frames_held(session, stream->codecpar);
        frameBytes = borderedPixels * (frames > 0 ? frames * av_get_padded_bits_per_pixel(format) / 8 + 4 : (converts ? 115 : 112));
    }
    int64_t software = frameBytes + thread_bytes(session, stream->codecpar->codec_id, pixels, format) + 2 * 1024 * 1024;
    int64_t hardware = pixels * (format && format->comp[0].depth > 8 ? (session->platform ? 8 : 16) : 4) + 2 * 1024 * 1024;
    return (MDWorkingEstimate){ software, hardware < software ? hardware : software, output_bytes(session, stream->codecpar) };
}

static bool reserve_working(MDSession *session, int64_t bytes, int64_t outputBytes) {
    MDReservingOutputBytes = outputBytes;
    bool accepted = !session->reserveWorking || session->reserveWorking(session->workingContext, bytes);
    MDReservingOutputBytes = 0;
    return accepted;
}

static MDWorkingEstimate reserve_threads(MDSession *session, const AVStream *stream) {
    for (session->threads = FFMAX(session->threadLimit, 1);; session->threads--) {
        MDWorkingEstimate estimate = working_estimate(session, stream);
        if (session->threads == 1 || !session->reserveWorking) return estimate;
        if (estimate.software + estimate.output <= MDThreadedFilmBytes && reserve_working(session, estimate.software, estimate.output)) return estimate;
    }
}

static int64_t export_bytes(MDSession *session, const AVStream *stream, MDSessionOptions options) {
    int threads = session->threads;
    options.editPixels = 1;
    session->threads = thread_limit(stream->codecpar, &options);
    MDWorkingEstimate estimate = working_estimate(session, stream);
    session->threads = threads;
    return estimate.software + estimate.output;
}

static void picture_released(void *opaque, uint8_t *data) {
    (void)data;
    atomic_fetch_sub(&((MDSession *)opaque)->pictures, 1);
}

static int take_picture(AVCodecContext *codec, AVFrame *frame, int flags) {
    MDSession *session = codec->opaque;
    if (hardware_frame(frame)) return avcodec_default_get_buffer2(codec, frame, flags);
    if (atomic_fetch_add(&session->pictures, 1) >= MDLargePicturesHeld + session->threads - 1) {
        atomic_fetch_sub(&session->pictures, 1);
        atomic_store(&session->lacksPictures, true);
        return AVERROR(ENOMEM);
    }
    AVBufferRef *taken = av_buffer_create((uint8_t *)session, 1, picture_released, session, 0);
    if (!taken) {
        atomic_fetch_sub(&session->pictures, 1);
        return AVERROR(ENOMEM);
    }
    av_buffer_unref(&frame->opaque_ref);
    frame->opaque_ref = taken;
    return avcodec_default_get_buffer2(codec, frame, flags);
}

static bool open_stream_codec(MDSession *session, AVStream *stream, const MDSessionOptions *options) {
    int padding = stream->codecpar->codec_id == AV_CODEC_ID_MPEG4 ? 128 : 0;
    int64_t alignedWidth = ((stream->codecpar->width + 63) & ~63) + padding;
    int64_t alignedHeight = ((stream->codecpar->height + 63) & ~63) + padding;
    MDWorkingEstimate estimate = reserve_threads(session, stream);
    const MDSessionPlatform *platform = options->platform;
    session->workingHardware = false;
    atomic_store(&session->lacksPictures, false);
    bool platformDecodes = session->video && !session->thumbnailInput && platform && platform->decodes(stream->codecpar);
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(stream->codecpar->format);
    bool subsampled = !format || (format->log2_chroma_w > 0 && format->log2_chroma_h > 0);
    const AVCodec *onCard = options->hardware && session->video && !session->thumbnailInput && !platform ? MDHardwareDecoder(stream->codecpar) : NULL;
    if (onCard && MDHardwareSharesMemory()) estimate.hardware = FFMIN(estimate.hardware + alignedWidth * alignedHeight * 16, estimate.software);
    bool prefersHardware = session->reserveWorking && session->video && !platformDecodes && options->hardware && (platform || onCard) && subsampled && estimate.hardware < estimate.software;
    if (session->reserveWorking && !reserve_working(session, platformDecodes || prefersHardware ? estimate.hardware : estimate.software, estimate.output)) return false;
    const AVCodec *codec = onCard ? onCard : select_decoder(stream->codecpar->codec_id, options->hardware && session->video ? platform : NULL);
    if (codec && session->format->codec_whitelist && !av_match_name(codec->name, session->format->codec_whitelist)) return false;
    int threads = session->threads;
    for (int attempt = 0; codec && attempt < 2; attempt++) {
        bool requiresHardware = codec->id == AV_CODEC_ID_AV1 && strcmp(codec->name, "av1") == 0;
        const AVCodec *fallback = requiresHardware ? avcodec_find_decoder_by_name("libdav1d") : NULL;
        session->codec = avcodec_alloc_context3(codec);
        if (!session->codec) return false;
        int result = avcodec_parameters_to_context(session->codec, stream->codecpar);
        if (result >= 0) {
            session->codec->max_pixels = session->thumbnailInput ? session->thumbnailInput->maximumPixels : (session->reserveWorking && session->video ? alignedWidth * alignedHeight : 16777216);
            session->codec->max_samples = 65536 * 64;
            if (!platform) session->codec->flags |= AV_CODEC_FLAG_COPY_OPAQUE;
            if (codec == onCard) MDHardwareAttach(session->codec, codec, session->timesOffCard == 0);
            session->threads = session->codec->hw_device_ctx ? 1 : threads;
            session->codec->thread_count = session->threads;
            session->codec->thread_type = session->threads > 1 ? FF_THREAD_FRAME : 0;
            if (session->reserveWorking && !platform && (is_large_hevc(stream->codecpar) || limits_pictures(session, stream))) {
                session->codec->opaque = session;
                session->codec->get_buffer2 = take_picture;
            }
            session->codec->pkt_timebase = stream->time_base;
            if (session->video && options->hardware && platform) platform->attachHardware(session->codec, codec);
            if (requiresHardware && !session->codec->hw_device_ctx) {
                result = AVERROR(ENOSYS);
            } else {
                result = avcodec_open2(session->codec, codec, NULL);
            }
        }
        if (result >= 0 && platformDecodes && !platform->open(options->platformContext, stream->codecpar)) result = AVERROR(ENOSYS);
        if (result >= 0) {
            session->softwareWorkingBytes = platformDecodes ? estimate.hardware : estimate.software;
            session->outputHeadroomBytes = estimate.output;
            session->platformDecodes = platformDecodes;
            session->usesCard = !platform && session->codec->hw_device_ctx;
            session->workingHardware = prefersHardware && session->codec->hw_device_ctx;
            if (!prefersHardware || session->workingHardware || reserve_working(session, estimate.software, estimate.output)) return true;
            avcodec_free_context(&session->codec);
            return false;
        }
        avcodec_free_context(&session->codec);
        if (!fallback && session->threads > 1) {
            threads = 1;
            fallback = codec;
        }
        codec = fallback;
    }
    return false;
}

static void adopt_extradata(AVCodecParameters *parameters, const AVPacket *packet) {
    size_t size = 0;
    const uint8_t *data = av_packet_get_side_data(packet, AV_PKT_DATA_NEW_EXTRADATA, &size);
    uint8_t *copy = data && size < INT_MAX - AV_INPUT_BUFFER_PADDING_SIZE ? av_mallocz(size + AV_INPUT_BUFFER_PADDING_SIZE) : NULL;
    if (!copy) return;
    memcpy(copy, data, size);
    av_free(parameters->extradata);
    parameters->extradata = copy;
    parameters->extradata_size = (int)size;
}

static int read_packet(MDSession *session) {
    int result;
    int skipped = 0;
    do {
        av_packet_unref(session->packet);
        result = av_read_frame(session->format, session->packet);
    } while (result >= 0 && session->packet->stream_index != session->stream && ++skipped < 16384);
    return result;
}

static bool finds_again(const MDSession *session, AVStream *stream, int64_t timestamp) {
    if (strcmp(session->format->iformat->name, "mpegts") == 0) return false;
    if (timestamp == AV_NOPTS_VALUE) return true;
    for (int index = 1; index < avformat_index_get_entries_count(stream); index++) {
        if (avformat_index_get_entry(stream, index)->timestamp < avformat_index_get_entry(stream, index - 1)->timestamp) return false;
    }
    return avformat_index_get_entry_from_timestamp(stream, timestamp, AVSEEK_FLAG_BACKWARD) != NULL;
}

static bool seek_to_resume(MDSession *session, AVStream *stream) {
    const AVPacket *key = session->packet;
    int64_t target = session->resume;
    for (int step = 0; step < MDReorderedPictures; step++) {
        if (av_seek_frame(session->format, session->stream, target, AVSEEK_FLAG_BACKWARD) < 0 || read_packet(session) < 0) return false;
        adopt_extradata(stream->codecpar, session->packet);
        if (key->pts < session->resume || (key->pts == session->resume && (session->resumePosition == MDAnyPosition || key->pos == session->resumePosition))) break;
        target = FFMIN(target, key->dts == AV_NOPTS_VALUE ? key->pts : key->dts) - 1;
    }
    av_packet_unref(session->packet);
    return av_seek_frame(session->format, session->stream, target, AVSEEK_FLAG_BACKWARD) >= 0;
}

static int32_t reopen_decoder(MDSession *session, AVStream *stream) {
    MDWorkingEstimate estimate = reserve_threads(session, stream);
    if (!reserve_working(session, session->timesOffCard == 1 && !MDHardwareSharesMemory() ? estimate.hardware : estimate.software, estimate.output)) return MDDecodeBackpressure;
    if (session->resume != AV_NOPTS_VALUE && !seek_to_resume(session, stream)) return MDDecodeError;
    session->draining = false;
    return open_stream_codec(session, stream, &(MDSessionOptions){ .hardware = session->timesOffCard == 1 }) ? MDDecodeFrame : MDDecodeError;
}

static void release_decoder(MDSession *session, AVStream *stream) {
    stream->codecpar->video_delay = session->codec->has_b_frames;
    av_frame_unref(session->frame);
    close_decoder(session);
    reserve_working(session, 0, 0);
}

bool MDSessionPause(MDSession *session) {
    if (!session || !session->codec || !session->sharedBudget || !session->video || session->usesCard || session->platform ||
        session->failed || session->pendingFrame || session->resume != AV_NOPTS_VALUE || session->shown < 0 || session->target != AV_NOPTS_VALUE) return false;
    AVStream *stream = session->format->streams[session->stream];
    if (!finds_again(session, stream, session->shown)) return false;
    session->resume = session->shown;
    session->resumePosition = session->shownPosition;
    session->resumeAfterShown = true;
    release_decoder(session, stream);
    return true;
}

static bool header_has_stream_info(AVFormatContext *format, bool editing) {
    if (!format->iformat || format->nb_streams != 1) return false;
    AVStream *stream = format->streams[0];
    const AVCodecParameters *parameters = stream->codecpar;
    if (strcmp(format->iformat->name, "matroska,webm") == 0 && parameters->codec_id == AV_CODEC_ID_VP9 && parameters->codec_type == AVMEDIA_TYPE_VIDEO &&
        stream->time_base.num > 0 && stream->time_base.den > 0 && format->duration > 0 && format->duration != AV_NOPTS_VALUE &&
        MDValidDimensions(parameters->width, parameters->height) && stream->avg_frame_rate.num > 0 && stream->avg_frame_rate.den > 0 &&
        (stream->sample_aspect_ratio.num > 0 || parameters->sample_aspect_ratio.num > 0)) return true;
    if (stream->time_base.num <= 0 || stream->time_base.den <= 0 || parameters->extradata_size <= 0 || parameters->extradata_size > 1048576 || !parameters->extradata) return false;
    if (strcmp(format->iformat->name, "ogg") == 0 && parameters->codec_id == AV_CODEC_ID_OPUS && parameters->codec_type == AVMEDIA_TYPE_AUDIO && stream->duration > 0 && stream->duration != AV_NOPTS_VALUE && parameters->sample_rate == 48000 && parameters->ch_layout.nb_channels > 0 && parameters->ch_layout.nb_channels <= 64) {
        int64_t duration = av_rescale_q(stream->duration, stream->time_base, AV_TIME_BASE_Q);
        if (duration <= 0 || duration == INT64_MAX) return false;
        format->duration = duration;
        return true;
    }
    if (editing && parameters->codec_id == AV_CODEC_ID_AV1 && is_large(parameters) && parameters->format == AV_PIX_FMT_NONE) return false;
    bool complete = strcmp(format->iformat->name, "mov,mp4,m4a,3gp,3g2,mj2") == 0 && stream->duration > 0 && stream->duration != AV_NOPTS_VALUE &&
        parameters->codec_type == AVMEDIA_TYPE_VIDEO && (parameters->codec_id == AV_CODEC_ID_MPEG4 || parameters->codec_id == AV_CODEC_ID_AV1) &&
        MDValidDimensions(parameters->width, parameters->height) && stream->avg_frame_rate.num > 0 && stream->avg_frame_rate.den > 0 &&
        (stream->sample_aspect_ratio.num > 0 || parameters->sample_aspect_ratio.num > 0);
    if (!complete) return false;
    int64_t duration = av_rescale_q(stream->duration, stream->time_base, AV_TIME_BASE_Q);
    if (duration <= 0 || duration == INT64_MAX) return false;
    format->duration = duration;
    return true;
}

void MDReadDisplay(AVFormatContext *format, AVStream *stream, MDMediaInfo *info) {
    AVRational aspect = av_guess_sample_aspect_ratio(format, stream, NULL);
    info->sampleAspectRatio = aspect.num > 0 && aspect.den > 0 ? av_q2d(aspect) : 1.0;
    info->transformA = 1;
    info->transformD = 1;
    const AVPacketSideData *matrix = av_packet_side_data_get(stream->codecpar->coded_side_data, stream->codecpar->nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX);
    if (matrix && matrix->size >= 9 * sizeof(int32_t)) {
        const int32_t *values = (const int32_t *)matrix->data;
        info->transformA = values[0] / 65536.0;
        info->transformB = values[1] / 65536.0;
        info->transformC = values[3] / 65536.0;
        info->transformD = values[4] / 65536.0;
        info->transformTX = values[6] / 65536.0;
        info->transformTY = values[7] / 65536.0;
        if (values[2] != 0 || values[5] != 0 || values[8] != 1073741824) info->transformA = NAN;
        double angle = -av_display_rotation_get(values) * (3.14159265358979323846 / 180.0);
        info->rotationRadians = isfinite(angle) ? angle : 0;
    }
}

static void include_audio(MDMediaInfo *info, const AVStream *stream) {
    if (stream->codecpar->codec_type != AVMEDIA_TYPE_AUDIO || (stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) return;
    double scale = stream->time_base.num > 0 && stream->time_base.den > 0 ? av_q2d(stream->time_base) : 0;
    double start = stream->start_time == AV_NOPTS_VALUE ? 0 : stream->start_time * scale;
    double duration = stream->duration > 0 ? stream->duration * scale : 0;
    if (info->audioCount < MDMaximumTracks) info->audio[info->audioCount++] = (MDTrackTime){start, duration};
}

static MDSession *open_session(int fd, void *input, int64_t size, MDInputRead read, const MDSessionOptions *options, bool thumbnail, MDThumbnailReserve reserve) {
    MDSession *session = calloc(1, sizeof(*session));
    if (!session) return NULL;
#if defined(_WIN32)
    session->fd = fd;
#else
    session->fd = fd >= 0 ? fcntl(fd, F_DUPFD_CLOEXEC, 0) : -1;
#endif
    session->size = size;
    session->workingContext = options->workingContext;
    session->reserveWorking = options->reserveWorking;
    session->platform = options->platform;
    session->isEdited = !options->platform && options->editPixels > 0;
    session->sharedBudget = options->sharedBudget;
    session->platformContext = options->platformContext;
    session->inputContext = input;
    session->inputRead = read;
    if (thumbnail) {
        session->thumbnailInput = thumbnail_input_create(input, size, read);
        if (!session->thumbnailInput || !session->thumbnailInput->maximumPixels) goto failed;
        MDThumbnailInput *source = session->thumbnailInput;
        int64_t workingBytes = source->frameWorkingBytes + source->metadataBytes + source->indexBytes + (int64_t)(source->maximumPacketBytes ? source->maximumPacketBytes : MD_THUMBNAIL_PACKET_LIMIT) * 2 + 8 * 1024 * 1024;
        if (reserve && !reserve(input, workingBytes)) goto failed;
        session->inputContext = session->thumbnailInput;
        session->inputRead = thumbnail_input_read;
    }
    bool video = options->video;
    session->video = video;
    session->stream = -1;
    session->resamplerFormat = AV_SAMPLE_FMT_NONE;
    session->nextAudioTimestamp = AV_NOPTS_VALUE;
    session->target = AV_NOPTS_VALUE;
    session->resume = AV_NOPTS_VALUE;
    session->shown = AV_NOPTS_VALUE;
    if (session->fd < 0 && !read) goto failed;
    session->format = avformat_alloc_context();
    uint8_t *buffer = av_malloc(65536);
    if (!session->format || !buffer) {
        av_free(buffer);
        goto failed;
    }
    session->io = avio_alloc_context(buffer, 65536, 0, session, read_bytes, NULL, seek_bytes);
    if (!session->io) {
        av_free(buffer);
        goto failed;
    }
    session->format->pb = session->io;
    session->format->flags |= AVFMT_FLAG_CUSTOM_IO;
    session->format->io_open = refuse_nested_io;
    session->format->max_streams = MDMaximumTracks;
    AVDictionary *formatOptions = NULL;
#if !defined(__APPLE__)
    bool webM = options->webMThumbnail;
#else
    bool webM = false;
#endif
    if (!MDInputOptions(&formatOptions, webM)) goto failed;
    if (options->ignoreEditList) av_dict_set(&formatOptions, "ignore_editlist", "1", 0);
    if (thumbnail) {
        av_dict_set(&formatOptions, "use_mfra_for", "0", 0);
    }
    int result = avformat_open_input(&session->format, NULL, thumbnail ? av_find_input_format("mov") : NULL, &formatOptions);
    av_dict_free(&formatOptions);
    if (result < 0) goto failed;
    if (!thumbnail && session->reserveWorking) {
        for (unsigned int index = 0; index < session->format->nb_streams; index++) {
            AVStream *stream = session->format->streams[index];
            if (stream->codecpar->codec_type != (video ? AVMEDIA_TYPE_VIDEO : AVMEDIA_TYPE_AUDIO) || (stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) continue;
            if (video && !MDValidDimensions(stream->codecpar->width, stream->codecpar->height)) continue;
            MDWorkingEstimate estimate = working_estimate(session, stream);
            if (!reserve_working(session, session->platform ? estimate.software : estimate.hardware, 0)) goto failed;
            break;
        }
    }
    if (!thumbnail && !header_has_stream_info(session->format, session->isEdited)) {
        AVDictionary *probeOptions[MDMaximumTracks] = {0};
        for (unsigned int index = 0; index < session->format->nb_streams && index < MDMaximumTracks; index++) {
            av_dict_set(&probeOptions[index], "threads", "1", 0);
            av_dict_set(&probeOptions[index], "thread_type", "0", 0);
        }
        result = avformat_find_stream_info(session->format, probeOptions);
        for (int index = 0; index < MDMaximumTracks; index++) av_dict_free(&probeOptions[index]);
        if (result < 0) goto failed;
    }
    bool foundTrack = false;
    for (unsigned int index = 0; index < session->format->nb_streams; index++) {
        AVStream *stream = session->format->streams[index];
        if (stream->codecpar->codec_type != (video ? AVMEDIA_TYPE_VIDEO : AVMEDIA_TYPE_AUDIO) || (stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) continue;
        foundTrack = true;
        if (stream->time_base.num <= 0 || stream->time_base.den <= 0 || stream->codecpar->extradata_size > 1048576) continue;
        if (video && !MDValidDimensions(stream->codecpar->width, stream->codecpar->height) && !(thumbnail && stream->codecpar->width == 0 && stream->codecpar->height == 0)) continue;
        if (!video && (stream->codecpar->sample_rate < 8000 || stream->codecpar->sample_rate > 192000 || stream->codecpar->ch_layout.nb_channels < 1 || stream->codecpar->ch_layout.nb_channels > 64)) continue;
        session->threadLimit = thumbnail ? 1 : thread_limit(stream->codecpar, options);
        if (!open_stream_codec(session, stream, options)) continue;
        session->stream = (int)index;
        if (thumbnail || session->format->iformat == av_find_input_format("mov")) {
            for (unsigned int other = 0; other < session->format->nb_streams; other++) {
                session->format->streams[other]->discard = other == index ? AVDISCARD_DEFAULT : AVDISCARD_ALL;
            }
        }
        session->info.width = video ? session->codec->width : 0;
        session->info.height = video ? session->codec->height : 0;
        session->info.sampleRate = video ? 0 : 44100;
        session->info.channels = video ? 0 : 2;
        session->info.duration = session->format->duration == AV_NOPTS_VALUE ? 0 : session->format->duration;
        session->info.durationTimescale = AV_TIME_BASE;
        AVRational rate = stream->avg_frame_rate.num != 0 && stream->avg_frame_rate.den != 0 ? stream->avg_frame_rate : stream->r_frame_rate;
        session->info.frameRate = video ? (rate.num != 0 && rate.den != 0 ? av_q2d(rate) : 1.0 / 24.0) : 0;
        session->info.exportBytes = video ? export_bytes(session, stream, *options) : 0;
        if (!video) include_audio(&session->info, stream);
        else if (options->editPixels == INT32_MAX) {
            for (unsigned int i = 0; i < session->format->nb_streams; i++) include_audio(&session->info, session->format->streams[i]);
        }
        MDReadDisplay(session->format, stream, &session->info);
        bool fitsOnePacket = session->format->duration > 0 && session->format->duration <= MDLongestOpusPacket;
        if (fitsOnePacket && stream->codecpar->codec_id == AV_CODEC_ID_OPUS && session->format->iformat == av_find_input_format("matroska")) av_seek_frame(session->format, session->stream, 0, AVSEEK_FLAG_BACKWARD);
        break;
    }
    if (session->stream < 0) { MDMissingTrack = !foundTrack; goto failed; }
    session->packet = av_packet_alloc();
    session->frame = av_frame_alloc();
    session->outputFrame = av_frame_alloc();
    if (!session->packet || !session->frame || !session->outputFrame) goto failed;
    return session;
failed:
    MDSessionClose(session);
    return NULL;
}

#if !defined(_WIN32)
MDSession *MDSessionOpenFile(int fd, const MDSessionOptions *options) {
    MDMissingTrack = false;
    struct stat status;
    int flags = fcntl(fd, F_GETFL);
    if (!options || flags < 0 || (flags & O_ACCMODE) != O_RDONLY || fstat(fd, &status) != 0 || !S_ISREG(status.st_mode) || status.st_size <= 0 || status.st_size > INT64_C(68719476736)) return NULL;
    return open_session(fd, NULL, status.st_size, NULL, options, false, NULL);
}
#endif

MDSession *MDSessionOpenInput(void *input, int64_t size, MDInputRead read, const MDSessionOptions *options) {
    MDMissingTrack = false;
    if (!options || !input || !read || size <= 0 || size > INT64_C(68719476736)) return NULL;
    return open_session(-1, input, size, read, options, false, NULL);
}

MDSession *MDSessionOpenThumbnailInput(void *input, int64_t size, MDInputRead read, MDThumbnailReserve reserve, const MDSessionOptions *options) {
    MDMissingTrack = false;
    if (!options || !input || !read || size <= 0 || size > INT64_C(68719476736)) return NULL;
    return open_session(-1, input, size, read, options, true, reserve);
}

MDMediaInfo MDSessionGetInfo(const MDSession *session) {
    return session ? session->info : (MDMediaInfo){0};
}

bool MDFrameGetLayout(const AVFrame *frame, MDFrameLayout *layout) {
    if (!MDValidDimensions(frame->width, frame->height)) return false;
    layout->alpha = frame->format == AV_PIX_FMT_YUVA420P;
    layout->tenBit = frame->format == AV_PIX_FMT_YUV420P10LE || frame->format == AV_PIX_FMT_P010LE;
    layout->packed = frame->format == AV_PIX_FMT_NV12 || frame->format == AV_PIX_FMT_P010LE;
    layout->fullRange = frame->color_range == AVCOL_RANGE_JPEG || frame->format == AV_PIX_FMT_YUVJ420P;
    layout->planeCount = layout->alpha ? 3 : 2;
    return layout->alpha || layout->tenBit || layout->packed || frame->format == AV_PIX_FMT_YUV420P || frame->format == AV_PIX_FMT_YUVJ420P;
}

bool MDFrameWritePlane(const AVFrame *frame, int plane, uint8_t *destination, size_t stride, size_t rows) {
    MDFrameLayout layout;
    if (!destination || !MDFrameGetLayout(frame, &layout) || plane < 0 || plane >= layout.planeCount) return false;
    int elementBytes = layout.tenBit ? 2 : 1;
    int chromaWidth = (frame->width + 1) / 2;
    int rowBytes = (plane == 1 ? chromaWidth * 2 : frame->width) * elementBytes;
    int height = plane == 1 ? (frame->height + 1) / 2 : frame->height;
    if (stride < (size_t)rowBytes || rows < (size_t)height || (layout.tenBit && (((uintptr_t)destination | stride) & 1))) return false;
    if (plane == 1 && !layout.packed) {
        if (!frame->data[1] || !frame->data[2] || frame->linesize[1] < chromaWidth * elementBytes || frame->linesize[2] < chromaWidth * elementBytes) return false;
        for (int row = 0; row < height; row++) {
            const uint8_t *cb = frame->data[1] + (size_t)row * frame->linesize[1];
            const uint8_t *cr = frame->data[2] + (size_t)row * frame->linesize[2];
            uint8_t *pixels = destination + row * stride;
            for (int column = 0; column < chromaWidth; column++) {
                if (layout.tenBit) {
                    ((uint16_t *)pixels)[column * 2] = ((const uint16_t *)cb)[column] << 6;
                    ((uint16_t *)pixels)[column * 2 + 1] = ((const uint16_t *)cr)[column] << 6;
                } else {
                    pixels[column * 2] = cb[column];
                    pixels[column * 2 + 1] = cr[column];
                }
            }
        }
        return true;
    }
    int source = plane == 2 ? 3 : plane;
    if (!frame->data[source] || frame->linesize[source] < rowBytes) return false;
    for (int row = 0; row < height; row++) {
        const uint8_t *line = frame->data[source] + (size_t)row * frame->linesize[source];
        if (layout.tenBit && !layout.packed) {
            uint16_t *pixels = (uint16_t *)(destination + row * stride);
            for (int column = 0; column < frame->width; column++) pixels[column] = ((const uint16_t *)line)[column] << 6;
        } else {
            memcpy(destination + row * stride, line, rowBytes);
        }
    }
    return true;
}

bool MDSessionCopyPlane(const MDSession *session, int plane, uint8_t *destination, size_t stride, size_t capacity) {
    if (!session || stride == 0) return false;
    return MDFrameWritePlane(session->outputFrame, plane, destination, stride, capacity / stride);
}

bool MDSessionCopyAudio(const MDSession *session, uint8_t *destination, size_t capacity) {
    if (!session || !destination || session->audioByteCount <= 0 || capacity < (size_t)session->audioByteCount) return false;
    memcpy(destination, session->audio, (size_t)session->audioByteCount);
    return true;
}

static bool reserve_conversion(MDSession *session) {
    if (!session->reserveWorking || session->thumbnailInput) return true;
    session->convertedFormat = session->frame->format;
    MDWorkingEstimate estimate = working_estimate(session, session->format->streams[session->stream]);
    if (estimate.software <= session->softwareWorkingBytes) return true;
    if (!reserve_working(session, estimate.software, estimate.output)) return false;
    session->softwareWorkingBytes = estimate.software;
    return true;
}

static bool converts_to_420(const AVFrame *frame, const AVPixFmtDescriptor *format) {
    const uint64_t refused = AV_PIX_FMT_FLAG_BE | AV_PIX_FMT_FLAG_PAL | AV_PIX_FMT_FLAG_BITSTREAM | AV_PIX_FMT_FLAG_HWACCEL | AV_PIX_FMT_FLAG_RGB | AV_PIX_FMT_FLAG_BAYER | AV_PIX_FMT_FLAG_FLOAT;
    if (!format || !(format->flags & AV_PIX_FMT_FLAG_PLANAR) || (format->flags & refused) || format->nb_components < 3 || !MDValidDimensions(frame->width, frame->height)) return false;
    if (frame->colorspace == AVCOL_SPC_RGB || frame->colorspace == AVCOL_SPC_YCGCO || frame->colorspace >= AVCOL_SPC_ICTCP) return false;
    int sampleBytes = format->comp[0].depth > 8 ? 2 : 1;
    for (int plane = 0; plane < format->nb_components; plane++) {
        AVComponentDescriptor component = format->comp[plane];
        int width = plane == 1 || plane == 2 ? AV_CEIL_RSHIFT(frame->width, format->log2_chroma_w) : frame->width;
        if (component.plane != plane || component.step != sampleBytes || component.offset != 0 || component.shift != 0 || component.depth != format->comp[0].depth) return false;
        if (!frame->data[plane] || FFABS((int64_t)frame->linesize[plane]) < width * sampleBytes) return false;
    }
    return true;
}

static void convert_plane(const AVFrame *source, const AVPixFmtDescriptor *format, AVFrame *target, int plane, int targetDepth) {
    bool chroma = plane == 1 || plane == 2;
    int span = chroma ? 2 : 1;
    int shiftX = chroma ? format->log2_chroma_w : 0;
    int shiftY = chroma ? format->log2_chroma_h : 0;
    int lastColumn = AV_CEIL_RSHIFT(source->width, shiftX) - 1;
    int lastRow = AV_CEIL_RSHIFT(source->height, shiftY) - 1;
    int width = (source->width + span - 1) / span;
    int height = (source->height + span - 1) / span;
    int depth = format->comp[0].depth;
    int shift = 2 + depth - targetDepth;
    int maximum = (1 << targetDepth) - 1;
    for (int row = 0; row < height; row++) {
        const uint8_t *upper = source->data[plane] + (ptrdiff_t)((row * span) >> shiftY) * source->linesize[plane];
        const uint8_t *lower = source->data[plane] + (ptrdiff_t)FFMIN((row * span + span - 1) >> shiftY, lastRow) * source->linesize[plane];
        uint8_t *line = target->data[plane] + (ptrdiff_t)row * target->linesize[plane];
        for (int column = 0; column < width; column++) {
            int left = (column * span) >> shiftX;
            int right = FFMIN((column * span + span - 1) >> shiftX, lastColumn);
            int sum = depth > 8 ? ((const uint16_t *)upper)[left] + ((const uint16_t *)upper)[right] + ((const uint16_t *)lower)[left] + ((const uint16_t *)lower)[right] : upper[left] + upper[right] + lower[left] + lower[right];
            int value = FFMIN((sum + (1 << (shift - 1))) >> shift, maximum);
            if (targetDepth > 8) ((uint16_t *)line)[column] = value;
            else line[column] = value;
        }
    }
}

static MDSessionOutput convert_output(MDSession *session, bool fullRange) {
    const AVFrame *frame = session->frame;
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(frame->format);
    if (!converts_to_420(frame, format)) return MDSessionOutputFailed;
    bool alpha = format->nb_components == 4;
    AVFrame *target = session->outputFrame;
    target->width = frame->width;
    target->height = frame->height;
    target->format = alpha ? AV_PIX_FMT_YUVA420P : (format->comp[0].depth > 8 ? AV_PIX_FMT_YUV420P10LE : AV_PIX_FMT_YUV420P);
    target->color_range = fullRange ? AVCOL_RANGE_JPEG : AVCOL_RANGE_MPEG;
    if (av_frame_get_buffer(target, 0) < 0) return MDSessionOutputFailed;
    for (int plane = 0; plane < format->nb_components; plane++) convert_plane(frame, format, target, plane, target->format == AV_PIX_FMT_YUV420P10LE ? 10 : 8);
    return MDSessionOutputReady;
}

static bool affords_frame(MDSession *session) {
    MDFrameLayout layout;
    if (session->platform) return true;
    if (MDFrameGetLayout(session->frame, &layout)) {
        if (!layout.alpha || !session->isEdited || !session->reserveWorking) return true;
        session->decodesAlpha = true;
        int64_t bytes = output_bytes(session, session->format->streams[session->stream]->codecpar);
        if (bytes <= session->outputHeadroomBytes) return true;
        if (!reserve_working(session, session->softwareWorkingBytes, bytes)) return false;
        session->outputHeadroomBytes = bytes;
        return true;
    }
    return !converts_to_420(session->frame, av_pix_fmt_desc_get(session->frame->format)) || reserve_conversion(session);
}

static MDSessionOutput retain_output(MDSession *session, MDSessionFrame *output) {
    MDFrameLayout layout;
    if (MDFrameGetLayout(session->frame, &layout)) {
        av_frame_move_ref(session->outputFrame, session->frame);
    } else {
        MDSessionOutput result = convert_output(session, output->fullRange);
        if (result != MDSessionOutputReady) return result;
        if (!MDFrameGetLayout(session->outputFrame, &layout)) return MDSessionOutputFailed;
    }
    output->layout = layout;
    output->videoRange420 = !layout.alpha && !layout.tenBit && !layout.fullRange;
    return MDSessionOutputReady;
}

static int read_audio(MDSession *session, AVFrame *frame, MDSessionFrame *output) {
    int channels = session->info.channels;
    int samples = frame ? frame->nb_samples : 0;
    int capacity = swr_get_out_samples(session->resampler, samples);
    if (!frame && capacity == 0) return 0;
    if (capacity < 1 || capacity > 131072) return -1;
    int bytes = capacity * channels * 2;
    if (bytes > session->audioCapacity) {
        uint8_t *audio = av_realloc(session->audio, bytes);
        if (!audio) return -1;
        session->audio = audio;
        session->audioCapacity = bytes;
    }
    int count = swr_convert(session->resampler, &session->audio, capacity, frame ? (const uint8_t **)frame->extended_data : NULL, samples);
    if (count <= 0) return count;
    if (session->resamplerRate != session->info.sampleRate) {
        output->pts = session->nextOutputSample;
        output->timescale = session->info.sampleRate;
        output->duration = count;
        if (__builtin_add_overflow(output->pts, count, &session->nextOutputSample)) return -1;
    }
    output->audioBytes = session->audio;
    output->audioByteCount = count * channels * 2;
    session->audioByteCount = output->audioByteCount;
    output->sampleCount = count;
    output->sampleRate = session->info.sampleRate;
    output->channels = channels;
    return 1;
}

static int convert_audio(MDSession *session, AVFrame *frame, MDSessionFrame *output) {
    if (frame->sample_rate < 8000 || frame->sample_rate > 192000 || frame->nb_samples < 1 || frame->nb_samples > 65536 || frame->ch_layout.nb_channels < 1 || frame->ch_layout.nb_channels > 64) return -1;
    int channels = session->info.channels;
    if (!session->resampler || session->resamplerRate != frame->sample_rate || session->resamplerFormat != frame->format || av_channel_layout_compare(&session->resamplerLayout, &frame->ch_layout) != 0) {
        swr_free(&session->resampler);
        av_channel_layout_uninit(&session->resamplerLayout);
        AVChannelLayout destination;
        av_channel_layout_default(&destination, channels);
        int result = swr_alloc_set_opts2(&session->resampler, &destination, AV_SAMPLE_FMT_S16, session->info.sampleRate, &frame->ch_layout, (enum AVSampleFormat)frame->format, frame->sample_rate, 0, NULL);
        av_channel_layout_uninit(&destination);
        if (result < 0 || swr_init(session->resampler) < 0 || av_channel_layout_copy(&session->resamplerLayout, &frame->ch_layout) < 0) return -1;
        session->nextOutputSample = AV_NOPTS_VALUE;
        session->resamplerRate = frame->sample_rate;
        session->resamplerFormat = frame->format;
    }
    int rate = session->info.sampleRate;
    if (frame->sample_rate != rate) {
        int64_t start = av_rescale(output->pts, rate, output->timescale);
        if (start == AV_NOPTS_VALUE || __builtin_sub_overflow(start, swr_get_delay(session->resampler, rate), &start)) return -1;
        int64_t tolerance = av_rescale_rnd(1, rate, output->timescale, AV_ROUND_UP);
        int64_t gap;
        if (session->nextOutputSample == AV_NOPTS_VALUE || __builtin_sub_overflow(start, session->nextOutputSample, &gap) || gap < -tolerance || gap > tolerance) {
            session->nextOutputSample = start;
        }
    }
    return read_audio(session, frame, output);
}

static int read_thumbnail_packet(MDSession *session) {
    int result = read_packet(session);
    if (result < 0 || !(session->packet->flags & AV_PKT_FLAG_DISCARD)) return result;
    AVPacket *preroll = av_packet_clone(session->packet);
    if (!preroll) return AVERROR(ENOMEM);
    if (av_seek_frame(session->format, session->stream, 0, 0) >= 0) {
        for (int attempt = 0; attempt < 64; attempt++) {
            av_packet_unref(session->packet);
            result = av_read_frame(session->format, session->packet);
            if (result < 0) break;
            if (session->packet->stream_index == session->stream && (session->packet->flags & (AV_PKT_FLAG_KEY | AV_PKT_FLAG_DISCARD)) == AV_PKT_FLAG_KEY) {
                av_packet_free(&preroll);
                return result;
            }
        }
    }
    av_packet_unref(session->packet);
    av_packet_move_ref(session->packet, preroll);
    av_packet_free(&preroll);
    session->packet->flags &= ~AV_PKT_FLAG_DISCARD;
    return 0;
}

static void describe_color(const AVFrame *frame, MDSessionFrame *output) {
    output->colorMatrix = frame->colorspace == AVCOL_SPC_BT709 ? 2 : 1;
    if (frame->colorspace == AVCOL_SPC_BT2020_NCL || frame->colorspace == AVCOL_SPC_BT2020_CL) output->colorMatrix = 3;
    output->colorPrimaries = frame->color_primaries == AVCOL_PRI_BT2020 ? 3 : (frame->color_primaries == AVCOL_PRI_SMPTE170M ? 2 : 1);
    output->transferFunction = frame->color_trc == AVCOL_TRC_SMPTE2084 ? 3 : (frame->color_trc == AVCOL_TRC_ARIB_STD_B67 ? 4 : (frame->color_trc == AVCOL_TRC_IEC61966_2_1 ? 2 : 1));
    output->fullRange = frame->color_range == AVCOL_RANGE_JPEG || frame->format == AV_PIX_FMT_YUVJ420P || frame->format == AV_PIX_FMT_YUVJ422P || frame->format == AV_PIX_FMT_YUVJ444P;
    output->hardwareAccelerated = hardware_frame(frame);
}

static bool lacks_h264_color(const AVCodecParameters *parameters, const AVFrame *frame) {
    return parameters->codec_id == AV_CODEC_ID_H264 &&
        frame->colorspace == AVCOL_SPC_UNSPECIFIED && parameters->color_space == AVCOL_SPC_UNSPECIFIED &&
        frame->color_primaries == AVCOL_PRI_UNSPECIFIED && parameters->color_primaries == AVCOL_PRI_UNSPECIFIED &&
        frame->color_trc == AVCOL_TRC_UNSPECIFIED && parameters->color_trc == AVCOL_TRC_UNSPECIFIED;
}

static MDSessionOutput output_video(MDSession *session, const AVCodecParameters *parameters, MDSessionFrame *output) {
    AVFrame *frame = session->frame;
    output->width = frame->width;
    output->height = frame->height;
    describe_color(frame, output);
    if (!session->platform && hardware_frame(frame) && !MDHardwareCopyBack(frame)) return MDSessionOutputFailed;
    bool infersColor = lacks_h264_color(parameters, frame);
    bool professional = !session->platform && parameters->codec_id == AV_CODEC_ID_PRORES;
    bool infersMatrix = infersColor || (professional && frame->colorspace == AVCOL_SPC_UNSPECIFIED);
    bool infersPrimaries = infersColor || (professional && frame->color_primaries == AVCOL_PRI_UNSPECIFIED);
    MDSessionOutput result = session->platform ? session->platform->output(session->platformContext, parameters, frame, output) : retain_output(session, output);
    if (result == MDSessionOutputReady && (professional || output->videoRange420)) {
        bool hd = output->width >= (session->thumbnailInput && professional ? 1280 : 705) || output->height > 576;
        if (infersMatrix) output->colorMatrix = hd ? 2 : 1;
        if (infersPrimaries) output->colorPrimaries = hd ? 1 : 2;
    }
    return result;
}

void MDSessionReleaseOutput(MDSession *session) {
    if (!session) return;
    av_frame_unref(session->outputFrame);
    session->audioByteCount = 0;
}

static bool ends_before_target(const MDSession *session, int64_t timestamp, int64_t duration) {
    int64_t end;
    return session->target != AV_NOPTS_VALUE && timestamp != AV_NOPTS_VALUE && duration > 0 && !__builtin_add_overflow(timestamp, duration, &end) &&
        av_compare_ts(end, session->format->streams[session->stream]->time_base, session->target, session->targetUnit) <= 0;
}

static bool seek_session(MDSession *session, int64_t value, int32_t timescale, int64_t secondsBefore) {
    if (!session || value < 0 || timescale <= 0 || session->failed) return false;
    AVStream *stream = session->format->streams[session->stream];
    int64_t timestamp = av_rescale_q(value, (AVRational){1, timescale}, stream->time_base);
    if (timestamp < 0 || timestamp == INT64_MAX) return false;
    int64_t start = FFMAX(timestamp - av_rescale_q(secondsBefore, (AVRational){1, 1}, stream->time_base), 0);
    if (av_seek_frame(session->format, session->stream, start, AVSEEK_FLAG_BACKWARD) < 0) return false;
    if (session->codec) {
        avcodec_flush_buffers(session->codec);
        while (avcodec_receive_frame(session->codec, session->frame) >= 0) av_frame_unref(session->frame);
    } else session->convertedFormat = 0;
    av_packet_unref(session->packet);
    av_frame_unref(session->frame);
    MDSessionReleaseOutput(session);
    swr_free(&session->resampler);
    av_channel_layout_uninit(&session->resamplerLayout);
    session->resamplerFormat = AV_SAMPLE_FMT_NONE;
    session->nextAudioTimestamp = AV_NOPTS_VALUE;
    session->target = session->video && value > 0 ? value : AV_NOPTS_VALUE;
    session->targetUnit = (AVRational){1, timescale};
    session->shown = AV_NOPTS_VALUE;
    session->resumeAfterShown = false;
    session->checksSeek = secondsBefore == 0 && session->target != AV_NOPTS_VALUE;
    session->draining = false;
    session->pendingFrame = false;
    session->resume = AV_NOPTS_VALUE;
    return true;
}

static bool starts_after_target(const MDSession *session, int64_t timestamp) {
    return session->target != AV_NOPTS_VALUE && timestamp != AV_NOPTS_VALUE && av_compare_ts(timestamp, session->format->streams[session->stream]->time_base, session->target, session->targetUnit) > 0;
}

static bool start_again(MDSession *session, AVStream *stream) {
    release_decoder(session, stream);
    if (session->usesCard) session->timesOffCard++;
    else session->keepsMany = true;
    session->usesCard = false;
    session->pendingFrame = false;
    if (session->shown == AV_NOPTS_VALUE) return session->target == AV_NOPTS_VALUE ? seek_session(session, 0, 1, 0) : seek_session(session, session->target, session->targetUnit.den, 1);
    session->resume = session->shown + 1;
    session->resumePosition = MDAnyPosition;
    session->resumeAfterShown = false;
    return true;
}

int32_t MDSessionRead(MDSession *session, MDSessionFrame *output) {
    if (!session || !output || session->failed) return MDDecodeError;
    memset(output, 0, sizeof(*output));
    MDSessionReleaseOutput(session);
    AVStream *stream = session->format->streams[session->stream];
    if (!session->codec) {
        if (session->draining && session->resume == AV_NOPTS_VALUE) return MDDecodeEnd;
        int32_t status = reopen_decoder(session, stream);
        session->failed = status == MDDecodeError;
        if (status != MDDecodeFrame) return status;
    }
    int64_t skippedPixels = 0;
    for (int attempt = 0; attempt < 16384; attempt++) {
        int result = session->pendingFrame ? 0 : (session->platformDecodes ? session->platform->receive(session->platformContext, stream->codecpar, session->frame) : avcodec_receive_frame(session->codec, session->frame));
        if (needs_many(session, stream)) break;
        if (result == 0) {
            if (session->video) {
                if (!MDValidDimensions(session->frame->width, session->frame->height)) break;
                session->info.width = session->frame->width;
                session->info.height = session->frame->height;
                if (session->usesCard && !hardware_frame(session->frame)) break;
                if (session->workingHardware && !hardware_frame(session->frame)) {
                    if (!reserve_working(session, session->softwareWorkingBytes, session->outputHeadroomBytes)) {
                        session->pendingFrame = true;
                        return MDDecodeBackpressure;
                    }
                    session->workingHardware = false;
                }
            }
            int64_t timestamp = session->video ? session->frame->best_effort_timestamp : session->frame->pts;
            if (timestamp == AV_NOPTS_VALUE) timestamp = session->video ? session->frame->pts : session->frame->best_effort_timestamp;
            if (!session->video && timestamp == AV_NOPTS_VALUE) timestamp = session->nextAudioTimestamp;
            int64_t duration = session->frame->duration;
            if (duration <= 0 && session->video) {
                AVRational rate = av_guess_frame_rate(session->format, stream, session->frame);
                if (rate.num > 0 && rate.den > 0) duration = av_rescale_q(1, av_inv_q(rate), stream->time_base);
            }
            if (duration <= 0 && !session->video && session->frame->sample_rate > 0) duration = av_rescale_q(session->frame->nb_samples, (AVRational){1, session->frame->sample_rate}, stream->time_base);
            if (!session->video) {
                if (timestamp == AV_NOPTS_VALUE || duration < 0 || __builtin_add_overflow(timestamp, duration, &session->nextAudioTimestamp)) session->nextAudioTimestamp = AV_NOPTS_VALUE;
            }
            bool timing = timestamp != AV_NOPTS_VALUE && duration >= 0 && !__builtin_mul_overflow(timestamp, stream->time_base.num, &output->pts) && !__builtin_mul_overflow(duration, stream->time_base.num, &output->duration);
            output->timescale = stream->time_base.den;
            bool landedLate = session->checksSeek && starts_after_target(session, timestamp);
            session->checksSeek = false;
            if (landedLate && seek_session(session, session->target, session->targetUnit.den, 1)) continue;
            bool isEarly = session->video && timing && ends_before_target(session, timestamp, duration);
            int64_t position = (intptr_t)session->frame->opaque;
            bool wasRead = session->resume != AV_NOPTS_VALUE && (timestamp < session->resume || (timestamp == session->resume && session->resumePosition != MDAnyPosition && position != session->resumePosition));
            if (session->video && timing && !affords_frame(session)) {
                session->pendingFrame = !finds_again(session, stream, timestamp);
                if (!session->pendingFrame) {
                    session->resume = timestamp;
                    session->resumePosition = position;
                    release_decoder(session, stream);
                }
                memset(output, 0, sizeof(*output));
                return MDDecodeBackpressure;
            }
            if (!wasRead) {
                wasRead = session->resumeAfterShown && timestamp == session->resume;
                session->resumeAfterShown = false;
                session->resume = AV_NOPTS_VALUE;
            }
            if (wasRead || (isEarly && skippedPixels < MDSkippedPixelsPerRead)) {
                skippedPixels += FFMAX((int64_t)session->frame->width * session->frame->height, MDSkippedFramePixels);
                session->pendingFrame = false;
                av_frame_unref(session->frame);
                if (!wasRead || skippedPixels < MDSkippedPixelsPerRead) continue;
                memset(output, 0, sizeof(*output));
                return MDDecodeBackpressure;
            }
            if (!isEarly) session->target = AV_NOPTS_VALUE;
            bool converted = false;
            if (timing) {
                if (session->video) {
                    MDSessionOutput outputResult = output_video(session, stream->codecpar, output);
                    if (outputResult == MDSessionOutputBusy) {
                        session->pendingFrame = true;
                        memset(output, 0, sizeof(*output));
                        return MDDecodeBackpressure;
                    }
                    converted = outputResult == MDSessionOutputReady;
                } else {
                    int audioStatus = convert_audio(session, session->frame, output);
                    if (audioStatus == 0) {
                        av_frame_unref(session->frame);
                        continue;
                    }
                    converted = audioStatus > 0;
                }
            }
            session->pendingFrame = false;
            av_frame_unref(session->frame);
            if (converted) {
                session->shown = timestamp;
                session->shownPosition = position;
                return MDDecodeFrame;
            }
            break;
        }
        if (result == AVERROR_EOF) {
            if (session->resampler && session->resamplerRate != session->info.sampleRate) {
                int status = read_audio(session, NULL, output);
                if (status < 0) break;
                if (status > 0) return MDDecodeFrame;
            }
            if ((session->convertedFormat || (session->sharedBudget && session->video && !session->usesCard)) && finds_again(session, stream, AV_NOPTS_VALUE)) {
                session->resume = AV_NOPTS_VALUE;
                release_decoder(session, stream);
            }
            return MDDecodeEnd;
        }
        if (result != AVERROR(EAGAIN) || session->draining) break;
        do {
            av_packet_unref(session->packet);
            result = session->thumbnailInput ? (session->thumbnailPacketSent ? AVERROR_EOF : read_thumbnail_packet(session)) : av_read_frame(session->format, session->packet);
        } while (result >= 0 && session->packet->stream_index != session->stream && ++attempt < 16384);
        if (result == AVERROR_EOF) {
            session->draining = true;
            result = session->platformDecodes ? session->platform->send(session->platformContext, NULL) : avcodec_send_packet(session->codec, NULL);
            if (result < 0) break;
        } else {
            if (result < 0 || session->packet->stream_index != session->stream || session->packet->size > 67108864) break;
            if (session->video) {
                if (!session->platform) {
                    session->decodesAlpha |= av_packet_get_side_data(session->packet, AV_PKT_DATA_MATROSKA_BLOCKADDITIONAL, NULL) != NULL;
                    adopt_extradata(stream->codecpar, session->packet);
                    session->packet->opaque = (void *)(intptr_t)session->packet->pos;
                }
                bool isUnneeded = attempt < MDSkippedPacketsPerRead && ends_before_target(session, session->packet->pts, session->packet->duration);
                session->codec->skip_frame = isUnneeded ? AVDISCARD_NONREF : AVDISCARD_DEFAULT;
            }
            result = session->platformDecodes ? session->platform->send(session->platformContext, session->packet) : avcodec_send_packet(session->codec, session->packet);
            session->thumbnailPacketSent = result >= 0 && !(session->packet->flags & AV_PKT_FLAG_DISCARD);
            if (result < 0) break;
        }
        av_packet_unref(session->packet);
    }
    memset(output, 0, sizeof(*output));
    if ((session->usesCard || needs_many(session, stream)) && start_again(session, stream)) return MDSessionRead(session, output);
    session->failed = true;
    return MDDecodeError;
}

bool MDSessionSeek(MDSession *session, int64_t value, int32_t timescale) {
    return seek_session(session, value, timescale, 0);
}

enum { MDMaximumSoundFrames = 1 << 22 };

struct MDEncoder {
    AVCodecContext *codec;
    AVFrame *frame;
    AVPacket *packet;
    SwrContext *resampler;
    AVAudioFifo *sounds;
    int64_t soundTime;
    bool isFinished;
};

void MDEncoderClose(MDEncoder *encoder) {
    if (!encoder) return;
    avcodec_free_context(&encoder->codec);
    av_frame_free(&encoder->frame);
    av_packet_free(&encoder->packet);
    swr_free(&encoder->resampler);
    av_audio_fifo_free(encoder->sounds);
    av_free(encoder);
}

static MDEncoder *open_encoder(const char *name) {
    const AVCodec *codec = avcodec_find_encoder_by_name(name);
    MDEncoder *encoder = codec ? av_mallocz(sizeof(MDEncoder)) : NULL;
    if (!encoder) return NULL;
    encoder->codec = avcodec_alloc_context3(codec);
    encoder->frame = av_frame_alloc();
    encoder->packet = av_packet_alloc();
    if (encoder->codec && encoder->frame && encoder->packet) return encoder;
    MDEncoderClose(encoder);
    return NULL;
}

static bool prepare_pictures(MDEncoder *encoder, const MDPictureEncoding *settings) {
    AVCodecContext *codec = encoder->codec;
    codec->width = settings->width;
    codec->height = settings->height;
    codec->pix_fmt = AV_PIX_FMT_YUV420P;
    codec->time_base = (AVRational){1, settings->timescale};
    codec->framerate = (AVRational){settings->frameRate, settings->frameRateBase};
    codec->gop_size = settings->keyFrameInterval;
    codec->max_b_frames = 0;
    codec->bit_rate = settings->bitRate;
    codec->rc_max_rate = settings->bitRate;
    codec->colorspace = settings->isBT601 ? AVCOL_SPC_SMPTE170M : AVCOL_SPC_BT709;
    codec->color_primaries = settings->isBT601 ? AVCOL_PRI_SMPTE170M : AVCOL_PRI_BT709;
    codec->color_trc = settings->isBT601 ? AVCOL_TRC_SMPTE170M : AVCOL_TRC_BT709;
    codec->color_range = settings->isFullRange ? AVCOL_RANGE_JPEG : AVCOL_RANGE_MPEG;
    codec->profile = AV_PROFILE_H264_HIGH;
    codec->slices = settings->threads;
    codec->thread_count = settings->threads;
    codec->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    if (avcodec_open2(codec, codec->codec, NULL) < 0) return false;
    encoder->frame->format = codec->pix_fmt;
    encoder->frame->width = codec->width;
    encoder->frame->height = codec->height;
    return av_frame_get_buffer(encoder->frame, 0) >= 0;
}

static bool prepare_sounds(MDEncoder *encoder, const MDSoundEncoding *settings) {
    static const double matrices[2][2][4] = {{{1}, {1, 1}}, {{0.5, 0.5}, {1, 0, 0, 1}}};
    AVCodecContext *codec = encoder->codec;
    AVChannelLayout input;
    av_channel_layout_default(&input, settings->inputChannels);
    av_channel_layout_default(&codec->ch_layout, settings->channels);
    codec->sample_rate = settings->rate;
    codec->sample_fmt = AV_SAMPLE_FMT_FLTP;
    codec->time_base = (AVRational){1, settings->rate};
    codec->bit_rate = settings->bitRate;
    codec->profile = AV_PROFILE_AAC_LOW;
    codec->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    if (avcodec_open2(codec, codec->codec, NULL) < 0 || codec->frame_size <= 0) return false;
    if (swr_alloc_set_opts2(&encoder->resampler, &codec->ch_layout, codec->sample_fmt, codec->sample_rate, &input, AV_SAMPLE_FMT_FLT, settings->inputRate, 0, NULL) < 0 ||
        swr_set_matrix(encoder->resampler, matrices[settings->inputChannels - 1][settings->channels - 1], settings->inputChannels) < 0 || swr_init(encoder->resampler) < 0) return false;
    encoder->sounds = av_audio_fifo_alloc(codec->sample_fmt, settings->channels, codec->frame_size);
    encoder->frame->format = codec->sample_fmt;
    encoder->frame->sample_rate = codec->sample_rate;
    encoder->frame->nb_samples = codec->frame_size;
    return encoder->sounds && av_channel_layout_copy(&encoder->frame->ch_layout, &codec->ch_layout) >= 0 && av_frame_get_buffer(encoder->frame, 0) >= 0;
}

int64_t MDEncoderLeastBytes(int64_t pixels) { return FFMIN(pixels * 24 + (8 << 20), pixels * 15 + (16 << 20)); }

int64_t MDEncoderThreadedBytes(int64_t pixels, int64_t budget) {
    int64_t bytes = pixels * 24 + (8 << 20);
    int64_t source = 4096 * 2304;
    int64_t decoder = av1_edit_bytes((4096 + 64) * (2304 + 64)) + (2 << 20) + MDWrittenHeadroomSurfaces * (source * 3 / 2 + 16384);
    return pixels > 640 * 480 && bytes + decoder <= budget ? bytes : 0;
}

MDEncoder *MDEncoderOpenPictures(const MDPictureEncoding *settings) {
    if (!settings || !MDValidDimensions(settings->width, settings->height) || (settings->width | settings->height) & 1 || settings->timescale <= 0 || settings->frameRate <= 0 ||
        settings->frameRateBase <= 0 || settings->keyFrameInterval <= 0 || settings->bitRate <= 0 || settings->threads <= 0) return NULL;
    MDEncoder *encoder = open_encoder("libopenh264");
    if (!encoder || prepare_pictures(encoder, settings)) return encoder;
    MDEncoderClose(encoder);
    return NULL;
}

MDEncoder *MDEncoderOpenSounds(const MDSoundEncoding *settings) {
    if (!settings || settings->inputChannels < 1 || settings->inputChannels > 2 || settings->channels < 1 || settings->channels > 2 || settings->inputRate <= 0 || settings->rate <= 0 || settings->bitRate <= 0) return NULL;
    MDEncoder *encoder = open_encoder("aac");
    if (!encoder || prepare_sounds(encoder, settings)) return encoder;
    MDEncoderClose(encoder);
    return NULL;
}

int32_t MDEncoderHeaderSize(const MDEncoder *encoder) { return encoder ? encoder->codec->extradata_size : 0; }

bool MDEncoderCopyHeader(const MDEncoder *encoder, uint8_t *destination, size_t capacity) {
    if (!encoder || !destination || encoder->codec->extradata_size <= 0 || capacity < (size_t)encoder->codec->extradata_size) return false;
    memcpy(destination, encoder->codec->extradata, (size_t)encoder->codec->extradata_size);
    return true;
}

bool MDEncoderWritePicture(MDEncoder *encoder, const uint8_t *planes, int64_t count, int64_t time) {
    if (!encoder || !planes || encoder->sounds || encoder->isFinished) return false;
    AVCodecContext *codec = encoder->codec;
    uint8_t *source[4];
    int lines[4];
    if (count != av_image_get_buffer_size(codec->pix_fmt, codec->width, codec->height, 1) ||
        av_image_fill_arrays(source, lines, planes, codec->pix_fmt, codec->width, codec->height, 1) < 0 || av_frame_make_writable(encoder->frame) < 0) return false;
    av_image_copy(encoder->frame->data, encoder->frame->linesize, (const uint8_t **)source, lines, codec->pix_fmt, codec->width, codec->height);
    encoder->frame->pts = time;
    return avcodec_send_frame(codec, encoder->frame) == 0;
}

static bool convert_sound(MDEncoder *encoder, const uint8_t *samples, int32_t frames) {
    int room = swr_get_out_samples(encoder->resampler, frames);
    if (room <= 0) return room == 0;
    uint8_t **output = NULL;
    if (av_samples_alloc_array_and_samples(&output, NULL, encoder->codec->ch_layout.nb_channels, room, encoder->codec->sample_fmt, 0) < 0) return false;
    int count = swr_convert(encoder->resampler, output, room, samples ? &samples : NULL, frames);
    bool isKept = count >= 0 && av_audio_fifo_write(encoder->sounds, (void **)output, count) == count;
    av_freep(&output[0]);
    av_freep(&output);
    return isKept;
}

bool MDEncoderWriteSound(MDEncoder *encoder, const uint8_t *samples, int32_t frames) {
    return encoder && samples && encoder->sounds && !encoder->isFinished && frames > 0 && frames <= MDMaximumSoundFrames && convert_sound(encoder, samples, frames);
}

bool MDEncoderFinish(MDEncoder *encoder) {
    if (!encoder || encoder->isFinished) return false;
    encoder->isFinished = true;
    return !encoder->sounds || convert_sound(encoder, NULL, 0);
}

static bool send_sound(MDEncoder *encoder, int count) {
    AVFrame *frame = encoder->frame;
    if (av_frame_make_writable(frame) < 0) return false;
    frame->nb_samples = count;
    if (av_audio_fifo_read(encoder->sounds, (void **)frame->data, count) != count) return false;
    frame->pts = encoder->soundTime;
    encoder->soundTime += count;
    return avcodec_send_frame(encoder->codec, frame) == 0;
}

static int feed_encoder(MDEncoder *encoder) {
    int size = encoder->codec->frame_size;
    int count = encoder->sounds ? av_audio_fifo_size(encoder->sounds) : 0;
    if (count > 0 && (count >= size || encoder->isFinished)) return send_sound(encoder, FFMIN(count, size)) ? 1 : -1;
    if (!encoder->isFinished) return 0;
    int result = avcodec_send_frame(encoder->codec, NULL);
    return result == 0 || result == AVERROR_EOF ? 1 : -1;
}

int32_t MDEncoderRead(MDEncoder *encoder, int64_t *time, bool *isKeyFrame) {
    if (!encoder || !time || !isKeyFrame) return -1;
    while (true) {
        av_packet_unref(encoder->packet);
        int result = avcodec_receive_packet(encoder->codec, encoder->packet);
        if (result == AVERROR_EOF) return 0;
        if (result == 0) {
            *time = encoder->packet->pts;
            *isKeyFrame = (encoder->packet->flags & AV_PKT_FLAG_KEY) != 0;
            return encoder->packet->size > 0 ? encoder->packet->size : -1;
        }
        if (result != AVERROR(EAGAIN)) return -1;
        int fed = feed_encoder(encoder);
        if (fed <= 0) return fed;
    }
}

bool MDEncoderCopyPacket(const MDEncoder *encoder, uint8_t *destination, size_t capacity) {
    if (!encoder || !destination || encoder->packet->size <= 0 || capacity < (size_t)encoder->packet->size) return false;
    memcpy(destination, encoder->packet->data, (size_t)encoder->packet->size);
    return true;
}
