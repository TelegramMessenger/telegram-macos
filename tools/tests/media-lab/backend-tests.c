#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/hwcontext.h>
#include <VideoToolbox/VideoToolbox.h>

static int probeCalls;
static int intercepted_probe(AVFormatContext *format, AVDictionary **options);
static int injectedAV1Failure;
static int injectedFailures;
static int intercepted_create_device(AVBufferRef **device, enum AVHWDeviceType type, const char *name, AVDictionary *options, int flags);
static int intercepted_open_codec(AVCodecContext *context, const AVCodec *codec, AVDictionary **options);
static Boolean intercepted_hardware_support(CMVideoCodecType codec);
#define avformat_find_stream_info intercepted_probe
#define av_hwdevice_ctx_create intercepted_create_device
#define avcodec_open2 intercepted_open_codec
#define VTIsHardwareDecodeSupported intercepted_hardware_support
#include "MediaDecodeFFmpeg.c"
#undef avformat_find_stream_info
#undef av_hwdevice_ctx_create
#undef avcodec_open2
#undef VTIsHardwareDecodeSupported
#include <assert.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static int intercepted_probe(AVFormatContext *format, AVDictionary **options) {
    probeCalls++;
    return avformat_find_stream_info(format, options);
}

static int intercepted_create_device(AVBufferRef **device, enum AVHWDeviceType type, const char *name, AVDictionary *options, int flags) {
    if (injectedAV1Failure == 1) {
        injectedFailures++;
        return AVERROR(ENOSYS);
    }
    if (injectedAV1Failure == 2) {
        *device = av_hwdevice_ctx_alloc(type);
        return *device ? 0 : AVERROR(ENOMEM);
    }
    return av_hwdevice_ctx_create(device, type, name, options, flags);
}

static int intercepted_open_codec(AVCodecContext *context, const AVCodec *codec, AVDictionary **options) {
    if (injectedAV1Failure == 2 && strcmp(codec->name, "av1") == 0) {
        injectedFailures++;
        return AVERROR(ENOSYS);
    }
    return avcodec_open2(context, codec, options);
}

static Boolean intercepted_hardware_support(CMVideoCodecType codec) {
    return injectedAV1Failure && codec == kCMVideoCodecType_AV1 ? true : VTIsHardwareDecodeSupported(codec);
}

static int checks;

static bool skip_surface_tests(void) {
    const char *value = getenv("MEDIA_BACKEND_SKIP_SURFACE_TESTS");
    return value != NULL && strcmp(value, "1") == 0;
}

static void require_at(bool value, int line) {
    checks++;
    if (!value) {
        fprintf(stderr, "backend check %d failed at line %d\n", checks, line);
        abort();
    }
}

#define require(value) require_at((value), __LINE__)

static void verify_video(const char *path) {
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    MDDecoder *decoder = MDDecoderOpen(fd, true, false);
    close(fd);
    require(decoder != NULL);
    MDMediaInfo info = MDDecoderGetInfo(decoder);
    require(info.width > 0 && info.height > 0 && info.durationTimescale > 0);
    if (skip_surface_tests()) {
        MDDecoderClose(decoder);
        return;
    }
    MDDecodedFrame first = {0};
    require(MDDecoderRead(decoder, &first) == 1);
    require(first.pixelBuffer != NULL && CVPixelBufferGetIOSurface(first.pixelBuffer) != NULL);
    require(first.timescale > 0 && first.duration >= 0);
    require(first.colorMatrix >= 1 && first.colorMatrix <= 3);
    require(first.colorPrimaries >= 1 && first.colorPrimaries <= 3);
    require(first.transferFunction >= 1 && first.transferFunction <= 4);
    CVPixelBufferRef held = CVPixelBufferRetain(first.pixelBuffer);
    size_t width = CVPixelBufferGetWidth(held);
    MDDecodedFrameRelease(&first);
    MDDecodedFrame next = {0};
    require(MDDecoderRead(decoder, &next) >= 0);
    require(CVPixelBufferGetWidth(held) == width);
    MDDecodedFrameRelease(&next);
    require(MDDecoderSeek(decoder, 0, 1000));
    require(MDDecoderRead(decoder, &next) == 1);
    MDDecodedFrameRelease(&next);
    MDDecoderClose(decoder);
    require(CVPixelBufferGetWidth(held) == width);
    CVPixelBufferRelease(held);
}

static void verify_pool_limit(const char *path) {
    if (skip_surface_tests()) return;
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    MDDecoder *decoder = MDDecoderOpen(fd, true, false);
    close(fd);
    require(decoder != NULL);
    MDDecodedFrame held[16] = {0};
    for (int index = 0; index < 16; index++) require(MDDecoderRead(decoder, &held[index]) == 1);
    MDDecodedFrame frame = {0};
    require(MDDecoderRead(decoder, &frame) == MDDecodeBackpressure);
    require(frame.pixelBuffer == NULL);
    MDDecodedFrameRelease(&held[0]);
    require(MDDecoderRead(decoder, &frame) == MDDecodeFrame);
    require(frame.pts > held[15].pts);
    MDDecodedFrameRelease(&frame);
    for (int index = 1; index < 16; index++) MDDecodedFrameRelease(&held[index]);
    MDDecoderClose(decoder);
}

static void verify_audio(const char *path) {
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    MDDecoder *decoder = MDDecoderOpen(fd, false, false);
    close(fd);
    require(decoder != NULL);
    MDDecodedFrame frame = {0};
    require(MDDecoderRead(decoder, &frame) == 1);
    require(frame.pixelBuffer == NULL && frame.audioBytes != NULL);
    require(frame.sampleRate == 44100 && frame.channels == 2);
    require(frame.sampleCount > 0 && frame.audioByteCount == frame.sampleCount * frame.channels * 2);
    require(frame.timescale > 0);
    MDDecodedFrameRelease(&frame);
    require(!MDDecoderSeek(decoder, -1, 1000));
    require(!MDDecoderSeek(decoder, 0, 0));
    require(!MDDecoderSeek(decoder, INT64_MAX, 1));
    require(MDDecoderSeek(decoder, 0, 1000));
    require(MDDecoderRead(decoder, &frame) == 1);
    MDDecodedFrameRelease(&frame);
    int totalFrames = 1;
    int result;
    while ((result = MDDecoderRead(decoder, &frame)) == 1) {
        require(frame.audioByteCount > 0 && frame.audioByteCount <= 524288);
        require(frame.audioByteCount == frame.sampleCount * frame.channels * 2);
        require(++totalFrames < 10000);
        MDDecodedFrameRelease(&frame);
    }
    require(result == 0);
    require(MDDecoderRead(decoder, &frame) == 0);
    MDDecoderClose(decoder);
}

static void verify_header_open(const char *path, bool video, bool probeExpected) {
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    probeCalls = 0;
    MDDecoder *decoder = MDDecoderOpen(fd, video, false);
    close(fd);
    require(decoder != NULL);
    require(probeCalls == (probeExpected ? 1 : 0));
    MDMediaInfo actual = MDDecoderGetInfo(decoder);
    require(actual.duration > 0);
    AVFormatContext *reference = NULL;
    require(avformat_open_input(&reference, path, NULL, NULL) == 0);
    require(avformat_find_stream_info(reference, NULL) >= 0);
    require(actual.duration == reference->duration);
    if (video) {
        AVStream *stream = reference->streams[0];
        AVRational rate = stream->avg_frame_rate.num && stream->avg_frame_rate.den ? stream->avg_frame_rate : stream->r_frame_rate;
        require(actual.frameRate == av_q2d(rate));
        require(actual.width == reference->streams[0]->codecpar->width);
        require(actual.height == reference->streams[0]->codecpar->height);
        require(actual.sampleAspectRatio == av_q2d(av_guess_sample_aspect_ratio(reference, reference->streams[0], NULL)));
    }
    avformat_close_input(&reference);
    MDDecoderClose(decoder);
}

static void verify_incomplete_webm_headers(const char *path) {
    AVFormatContext *format = NULL;
    require(avformat_open_input(&format, path, NULL, NULL) == 0);
    require(header_has_stream_info(format));
    AVStream *stream = format->streams[0];
    AVCodecParameters *parameters = stream->codecpar;
    int64_t duration = format->duration;
    format->duration = AV_NOPTS_VALUE;
    require(!header_has_stream_info(format));
    format->duration = duration;
    AVRational rate = stream->avg_frame_rate;
    stream->avg_frame_rate = (AVRational){0, 1};
    require(!header_has_stream_info(format));
    stream->avg_frame_rate = rate;
    int width = parameters->width;
    parameters->width = 0;
    require(!header_has_stream_info(format));
    parameters->width = width;
    enum AVCodecID codec = parameters->codec_id;
    parameters->codec_id = AV_CODEC_ID_VP8;
    require(!header_has_stream_info(format));
    parameters->codec_id = codec;
    require(header_has_stream_info(format));
    avformat_close_input(&format);
}

static void verify_buffered_audio(const char *path) {
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    MDDecoder *decoder = MDDecoderOpen(fd, false, false);
    close(fd);
    require(decoder != NULL);
    for (int pass = 0; pass < 2; pass++) {
        int64_t previous = -1;
        for (int index = 0; index < 16; index++) {
            MDDecodedFrame frame = {0};
            require(MDDecoderRead(decoder, &frame) == MDDecodeFrame);
            require(!decoder->failed);
            require(frame.sampleRate == 44100 && frame.channels == 2);
            require(frame.sampleCount > 0 && frame.audioByteCount == frame.sampleCount * 4);
            require(frame.pts > previous && frame.timescale == 192000);
            previous = frame.pts;
            MDDecodedFrameRelease(&frame);
        }
        MDDecodedFrame frame = {0};
        int status;
        while ((status = MDDecoderRead(decoder, &frame)) == MDDecodeFrame) {
            require(frame.pts == previous + 16);
            previous = frame.pts;
            MDDecodedFrameRelease(&frame);
        }
        require(status == MDDecodeEnd);
        require(previous == 1008);
        require(MDDecoderSeek(decoder, 0, 1000));
    }
    MDDecoderClose(decoder);
}

static int32_t read_input(void *context, int64_t offset, uint8_t *destination, int32_t count) {
    int fd = *(int *)context;
    return (int32_t)pread(fd, destination, (size_t)count, offset);
}

static int32_t read_bounded_input(void *context, int64_t offset, uint8_t *destination, int32_t count) {
    if (count > 512 * 1024) return -1;
    return read_input(context, offset, destination, count);
}

static int32_t oversized_input(void *context, int64_t offset, uint8_t *destination, int32_t count) {
    (void)context;
    (void)offset;
    (void)destination;
    return count + 1;
}

static bool deny_output(void *context, uint32_t surface, int64_t bytes) {
    (void)context;
    (void)surface;
    (void)bytes;
    return false;
}

static void release_denied_output(void *context, uint32_t surface) {
    (void)context;
    (void)surface;
}

static void verify_decoded_dimensions(const char *path) {
    int fd = open(path, O_RDONLY);
    struct stat status;
    require(fd >= 0 && fstat(fd, &status) == 0);
    for (int ranged = 0; ranged < 2; ranged++) {
        for (int hardware = 0; hardware < 2; hardware++) {
            MDDecoder *decoder = ranged ? SERVICE_OPEN_INPUT(&fd, status.st_size, read_input, true, hardware != 0, false) : SERVICE_OPEN(fd, true, hardware != 0, false);
            require(decoder != NULL);
            MDDecoderSetOutputBudget(decoder, (void *)1, deny_output, release_denied_output);
            MDDecodedFrame frame = {0};
            require(MDDecoderRead(decoder, &frame) == MDDecodeBackpressure);
            MDMediaInfo info = MDDecoderGetInfo(decoder);
            require(info.width == decoder->frame->width && info.height == decoder->frame->height);
            require(valid_dimensions(info.width, info.height));
            require(MDDecoderSeek(decoder, 0, 1000));
            require(MDDecoderRead(decoder, &frame) == MDDecodeBackpressure);
            require(MDDecoderGetInfo(decoder).width == info.width);
            MDDecodedFrameRelease(&frame);
            MDDecoderClose(decoder);
        }
    }
    close(fd);
}

static void verify_input_reader(const char *path) {
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    struct stat status;
    require(fstat(fd, &status) == 0);
    require(MDDecoderOpenInput(NULL, status.st_size, read_input, true, false) == NULL);
    require(MDDecoderOpenInput(&fd, 0, read_input, true, false) == NULL);
    require(MDDecoderOpenInput(&fd, INT64_MAX, read_input, true, false) == NULL);
    require(MDDecoderOpenInput(&fd, status.st_size, oversized_input, true, false) == NULL);
    MDDecoder *direct = MDDecoderOpen(fd, true, false);
    MDDecoder *remote = MDDecoderOpenInput(&fd, status.st_size, read_input, true, false);
    require(direct != NULL && remote != NULL);
    MDMediaInfo expected = MDDecoderGetInfo(direct);
    MDMediaInfo actual = MDDecoderGetInfo(remote);
    require(expected.width == actual.width && expected.height == actual.height);
    require(expected.duration == actual.duration && expected.durationTimescale == actual.durationTimescale);
    require(MDDecoderSeek(remote, 0, 1000));
    MDDecoderClose(direct);
    MDDecoderClose(remote);
    close(fd);
}

static void verify_large_video_read(const char *path) {
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    struct stat status;
    require(fstat(fd, &status) == 0);
    MDDecoder *direct = SERVICE_OPEN(fd, true, false, false);
    MDDecoder *ranged = SERVICE_OPEN_INPUT(&fd, status.st_size, read_bounded_input, true, false, false);
    require(direct != NULL && ranged != NULL);
    bool foundLargeVideoPacket = false;
    AVPacket *expected = av_packet_alloc();
    AVPacket *actual = av_packet_alloc();
    require(expected != NULL && actual != NULL);
    int result;
    while ((result = av_read_frame(direct->format, expected)) >= 0) {
        require(av_read_frame(ranged->format, actual) == result);
        require(expected->stream_index == actual->stream_index && expected->pts == actual->pts);
        require(expected->size == actual->size && expected->flags == actual->flags);
        require(memcmp(expected->data, actual->data, (size_t)expected->size) == 0);
        if (expected->stream_index == direct->stream && expected->size > 512 * 1024) foundLargeVideoPacket = true;
        av_packet_unref(expected);
        av_packet_unref(actual);
    }
    require(foundLargeVideoPacket);
    require(result == AVERROR_EOF && av_read_frame(ranged->format, actual) == AVERROR_EOF);
    av_packet_free(&expected);
    av_packet_free(&actual);
    MDDecoderClose(direct);
    MDDecoderClose(ranged);
    close(fd);
}

typedef struct {
    int active;
    int scopes;
} ExecutionScopes;

static void execution_enter(void *context) {
    ExecutionScopes *scopes = context;
    require(scopes->active == 0);
    scopes->active = 1;
    scopes->scopes++;
}

static void execution_leave(void *context) {
    ExecutionScopes *scopes = context;
    require(scopes->active == 1);
    scopes->active = 0;
}

static void verify_execution_scopes(const char *path) {
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    ExecutionScopes scopes = {0};
    MDDecoder *decoder = MDDecoderOpenScoped(fd, true, true, &scopes, execution_enter, execution_leave);
    close(fd);
    require(decoder != NULL);
    require(scopes.active == 0);
    require(scopes.scopes > 0);
    require(MDDecoderSeek(decoder, 0, 1000));
    require(scopes.active == 0);
    MDDecoderClose(decoder);
    require(scopes.active == 0);
}

static void verify_software_execution_policy(const char *path) {
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    ExecutionScopes scopes = {0};
    MDDecoder *decoder = MDDecoderOpenScoped(fd, true, false, &scopes, execution_enter, execution_leave);
    close(fd);
    require(decoder != NULL);
    require(scopes.scopes == 0);
    require(MDDecoderSeek(decoder, 0, 1000));
    require(scopes.active == 0);
    require(scopes.scopes == 0);
    MDDecoderClose(decoder);
    require(scopes.scopes == 0);
}

static void verify_hardware_format_compatibility(void) {
    const enum AVPixelFormat candidates[] = {AV_PIX_FMT_VIDEOTOOLBOX, AV_PIX_FMT_YUV422P, AV_PIX_FMT_NONE};
    AVCodecContext codec = {0};
    codec.sw_pix_fmt = AV_PIX_FMT_YUV422P;
    require(hardware_format(&codec, candidates) == AV_PIX_FMT_YUV422P);
    codec.sw_pix_fmt = AV_PIX_FMT_YUV444P;
    const enum AVPixelFormat fullChroma[] = {AV_PIX_FMT_VIDEOTOOLBOX, AV_PIX_FMT_YUV444P, AV_PIX_FMT_NONE};
    require(hardware_format(&codec, fullChroma) == AV_PIX_FMT_YUV444P);
    codec.sw_pix_fmt = AV_PIX_FMT_YUV420P;
    require(hardware_format(&codec, candidates) == AV_PIX_FMT_VIDEOTOOLBOX);
}

static void verify_software_codec_frame(const char *path, enum AVCodecID codecID) {
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    MDDecoder *decoder = MDDecoderOpen(fd, true, false);
    close(fd);
    require(decoder != NULL);
    require(decoder->codec->codec_id == codecID);
    bool decoded = false;
    for (int attempt = 0; attempt < 256 && !decoded; attempt++) {
        int result = avcodec_receive_frame(decoder->codec, decoder->frame);
        if (result == 0) {
            require(decoder->frame->width > 0 && decoder->frame->height > 0);
            require(decoder->frame->format != AV_PIX_FMT_VIDEOTOOLBOX);
            decoded = true;
            break;
        }
        require(result == AVERROR(EAGAIN));
        do {
            av_packet_unref(decoder->packet);
            result = av_read_frame(decoder->format, decoder->packet);
        } while (result >= 0 && decoder->packet->stream_index != decoder->stream);
        require(result >= 0);
        require(avcodec_send_packet(decoder->codec, decoder->packet) >= 0);
    }
    require(decoded);
    MDDecoderClose(decoder);
}

static void verify_display_matrix(const char *path) {
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    MDDecoder *decoder = MDDecoderOpen(fd, true, false);
    close(fd);
    require(decoder != NULL);
    MDMediaInfo info = MDDecoderGetInfo(decoder);
    require(info.transformA == -1);
    require(info.transformB == 0);
    require(info.transformC == 0);
    require(info.transformD == 1);
    require(info.transformTX == 1920);
    require(info.transformTY == 0);
    MDDecoderClose(decoder);
}

static void verify_av1_initialization_fallback(const char *path) {
    for (int failure = 1; failure <= 2; failure++) {
        injectedAV1Failure = failure;
        injectedFailures = 0;
        int fd = open(path, O_RDONLY);
        require(fd >= 0);
        MDDecoder *decoder = MDDecoderOpen(fd, true, true);
        close(fd);
        injectedAV1Failure = 0;
        require(injectedFailures == 1);
        require(decoder != NULL);
        require(strcmp(decoder->codec->codec->name, "libdav1d") == 0);
        require(decoder->codec->hw_device_ctx == NULL);
        require(decoder->codec->thread_count == 1);
        MDDecoderClose(decoder);
    }
}

static void verify_decoder_selection(void) {
    const AVCodec *mpeg4 = select_decoder(AV_CODEC_ID_MPEG4, true, true);
    require(mpeg4 != NULL && mpeg4->id == AV_CODEC_ID_MPEG4);
    const AVCodec *av1Hardware = select_decoder(AV_CODEC_ID_AV1, true, true);
    require(av1Hardware != NULL && strcmp(av1Hardware->name, "av1") == 0);
    require(supports_videotoolbox(av1Hardware));
    const AVCodec *av1Software = select_decoder(AV_CODEC_ID_AV1, false, true);
    require(av1Software != NULL && strcmp(av1Software->name, "libdav1d") == 0);
    require(select_decoder(AV_CODEC_ID_AV1, true, false) == av1Software);
    require(!supports_videotoolbox(av1Software));
    require(supports_videotoolbox(select_decoder(AV_CODEC_ID_H264, true, true)));
}

static void verify_planar_formats(void) {
    const enum AVPixelFormat formats[] = {AV_PIX_FMT_YUV422P, AV_PIX_FMT_YUV444P, AV_PIX_FMT_YUVJ422P, AV_PIX_FMT_YUVJ444P, AV_PIX_FMT_YUVA422P, AV_PIX_FMT_YUVA444P};
    for (size_t index = 0; index < sizeof(formats) / sizeof(formats[0]); index++) {
        MDDecoder decoder = {0};
        AVFrame *frame = av_frame_alloc();
        require(frame != NULL);
        frame->width = 17;
        frame->height = 13;
        frame->format = formats[index];
        frame->color_range = AVCOL_RANGE_JPEG;
        require(av_frame_get_buffer(frame, 32) == 0);
        const AVPixFmtDescriptor *descriptor = av_pix_fmt_desc_get(formats[index]);
        for (int plane = 0; plane < descriptor->nb_components; plane++) {
            int rows = plane == 1 || plane == 2 ? AV_CEIL_RSHIFT(frame->height, descriptor->log2_chroma_h) : frame->height;
            memset(frame->data[plane], 40 + 50 * plane, (size_t)frame->linesize[plane] * rows);
        }
        AVFrame *converted = planar_frame_for_420(&decoder, frame);
        require(converted != NULL);
        require(converted->format == (descriptor->nb_components == 4 ? AV_PIX_FMT_YUVA420P : AV_PIX_FMT_YUV420P));
        require(converted->color_range == AVCOL_RANGE_JPEG);
        require(converted->width == 17 && converted->height == 13);
        for (int plane = 0; plane < descriptor->nb_components; plane++) {
            int width = plane == 1 || plane == 2 ? 9 : 17;
            int height = plane == 1 || plane == 2 ? 7 : 13;
            for (int row = 0; row < height; row++) {
                for (int column = 0; column < width; column++) require(converted->data[plane][row * converted->linesize[plane] + column] == 40 + 50 * plane);
            }
        }
        frame->linesize[1] = -frame->linesize[1];
        require(planar_frame_for_420(&decoder, frame) == NULL);
        av_frame_free(&frame);
        av_frame_free(&decoder.downsampledFrame);
    }
}

static void verify_service_open(const char *path, bool video) {
    int fd = open(path, O_RDONLY);
    require(fd >= 0);
    struct stat status;
    require(fstat(fd, &status) == 0);
    for (int ignore = 0; ignore < 2; ignore++) {
        MDDecoder *direct = SERVICE_OPEN(fd, video, false, ignore != 0);
        MDDecoder *ranged = SERVICE_OPEN_INPUT(&fd, status.st_size, read_input, video, false, ignore != 0);
        require(direct != NULL);
        require(ranged != NULL);
        MDMediaInfo expected = MDDecoderGetInfo(direct);
        MDMediaInfo actual = MDDecoderGetInfo(ranged);
        require(expected.width == actual.width && expected.sampleRate == actual.sampleRate);
        require(expected.duration == actual.duration);
        require(MDDecoderSeek(direct, 0, 1000));
        require(MDDecoderSeek(ranged, 0, 1000));
        if (!video) {
            MDDecodedFrame a = {0}, b = {0};
            require(MDDecoderRead(direct, &a) == MDDecodeFrame);
            require(MDDecoderRead(ranged, &b) == MDDecodeFrame);
            require(a.audioByteCount > 0 && a.audioByteCount == b.audioByteCount);
            require(memcmp(a.audioBytes, b.audioBytes, (size_t)a.audioByteCount) == 0);
            MDDecodedFrameRelease(&a);
            MDDecodedFrameRelease(&b);
        }
        MDDecoderClose(direct);
        MDDecoderClose(ranged);
    }
    close(fd);
}

int main(int argc, char **argv) {
    if (argc == 2) {
        verify_large_video_read(argv[1]);
        printf("large video input: %d checks passed\n", checks);
        return 0;
    }
    require(argc == 12);
    verify_decoded_dimensions(argv[5]);
    CVPixelBufferRef warmed = MDDecoderPrewarm();
    if (!skip_surface_tests()) {
        require(warmed != NULL);
        require(CVPixelBufferGetWidth(warmed) == 16 && CVPixelBufferGetHeight(warmed) == 16);
    }
    if (warmed) CVPixelBufferRelease(warmed);
    verify_service_open(argv[1], true);
    verify_service_open(argv[3], true);
    verify_service_open(argv[4], false);
    int silent = open(argv[3], O_RDONLY);
    require(silent >= 0);
    require(MDDecoderOpen(silent, false, false) == NULL);
    require(MDDecoderLastOpenHadNoTrack());
    struct stat silentStatus;
    require(fstat(silent, &silentStatus) == 0);
    require(MDDecoderOpenInput(&silent, silentStatus.st_size, read_input, false, false) == NULL);
    require(MDDecoderLastOpenHadNoTrack());
    close(silent);
    int voiceOnly = open(argv[4], O_RDONLY);
    require(voiceOnly >= 0);
    require(MDDecoderOpen(voiceOnly, true, false) == NULL);
    require(MDDecoderLastOpenHadNoTrack());
    close(voiceOnly);
    require(MDDecoderOpen(-1, false, false) == NULL);
    require(!MDDecoderLastOpenHadNoTrack());
    verify_decoder_selection();
    verify_display_matrix(argv[7]);
    verify_av1_initialization_fallback(argv[6]);
    verify_planar_formats();
    verify_hardware_format_compatibility();
    verify_input_reader(argv[1]);
    verify_execution_scopes(argv[1]);
    verify_software_execution_policy(argv[1]);
    require(MDDecoderOpen(-1, true, false) == NULL);
    int descriptors[2];
    require(pipe(descriptors) == 0);
    require(MDDecoderOpen(descriptors[0], true, false) == NULL);
    close(descriptors[0]);
    close(descriptors[1]);
    char temporary[] = "/tmp/media-invalid-XXXXXX";
    int fd = mkstemp(temporary);
    require(fd >= 0);
    require(write(fd, "not media", 9) == 9);
    require(MDDecoderOpen(fd, true, false) == NULL);
    close(fd);
    fd = open(temporary, O_RDONLY);
    require(fd >= 0);
    require(MDDecoderOpen(fd, true, false) == NULL);
    close(fd);
    unlink(temporary);
    verify_video(argv[1]);
    verify_video(argv[2]);
    verify_video(argv[3]);
    verify_header_open(argv[3], true, false);
    verify_incomplete_webm_headers(argv[3]);
    for (int index = 9; index <= 10; index++) {
        verify_header_open(argv[index], true, false);
        int fd = open(argv[index], O_RDONLY);
        require(fd >= 0);
        MDDecoder *decoder = MDDecoderOpen(fd, true, false);
        close(fd);
        require(decoder != NULL);
        double rate = MDDecoderGetInfo(decoder).frameRate;
        require(fabs(rate - (index == 9 ? 7.5 : 29.97)) < 0.00001);
        require((int)rate == (index == 9 ? 7 : 29));
        MDDecoderClose(decoder);
    }
    verify_header_open(argv[4], false, false);
    verify_header_open(argv[5], true, true);
    verify_header_open(argv[6], true, false);
    verify_header_open(argv[8], false, true);
    verify_buffered_audio(argv[8]);
    verify_audio(argv[8]);
    verify_audio(argv[4]);
    verify_video(argv[5]);
    verify_video(argv[6]);
    verify_software_codec_frame(argv[5], AV_CODEC_ID_MPEG4);
    verify_software_codec_frame(argv[6], AV_CODEC_ID_AV1);
    verify_pool_limit(argv[1]);
    verify_large_video_read(argv[11]);
    printf("media backend: %d checks passed%s\n", checks, skip_surface_tests() ? "; IOSurface video frame checks explicitly skipped" : "");
    return 0;
}
