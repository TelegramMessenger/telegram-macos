#include "MediaDecodeFFmpeg.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOSurface/IOSurface.h>
#include <Accelerate/Accelerate.h>
#include <VideoToolbox/VideoToolbox.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <malloc/malloc.h>
#include <mach/mach.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/display.h>
#include <libavutil/hwcontext.h>
#include <libavutil/pixdesc.h>
#include <libswresample/swresample.h>
#include "MediaDecodeThumbnailInput.h"

static _Thread_local bool MDMissingTrack;
bool MDDecoderLastOpenHadNoTrack(void) { return MDMissingTrack; }
static _Thread_local int64_t MDReservingOutputBytes;
int64_t MDDecoderReservingOutputBytes(void) { return MDReservingOutputBytes; }

enum { MDOutputHeadroomSurfaces = 6 };
enum { MDMaximumInputReadBytes = 512 * 1024 };

struct MDDecoder {
    int fd;
    MDThumbnailInput *thumbnailInput;
    bool thumbnailPacketSent;
#if defined(MEDIA_DECODE_LAB_FAULTS)
    int labFaultCountdown;
    bool labHang;
#endif
    void *inputContext;
    MDInputRead inputRead;
    void *executionContext;
    MDExecutionCallback enterExecution;
    MDExecutionCallback leaveExecution;
    bool executionActive;
    bool preparingHardware;
    int64_t size;
    int64_t offset;
    AVFormatContext *format;
    AVIOContext *io;
    AVCodecContext *codec;
    AVPacket *packet;
    AVFrame *frame;
    AVFrame *softwareFrame;
    AVFrame *downsampledFrame;
    SwrContext *resampler;
    AVChannelLayout resamplerLayout;
    int resamplerRate;
    int resamplerFormat;
    uint8_t *audio;
    int audioCapacity;
    int64_t nextAudioTimestamp;
    int stream;
    bool video;
    bool draining;
    bool failed;
    bool pendingFrame;
    bool outputBackpressure;
    MDMediaInfo info;
    CVPixelBufferPoolRef pool;
    CFDictionaryRef poolLimits;
    CFDictionaryRef poolReuseLimits;
    void *budgetContext;
    MDWorkingReserve reserveWorking;
    int64_t softwareWorkingBytes;
    int64_t outputHeadroomBytes;
    bool workingHardware;
    MDOutputReserve reserveOutput;
    MDOutputRelease releaseOutput;
    uint32_t poolSurfaces[16];
    int poolSurfaceCount;
    int poolWidth;
    int poolHeight;
    OSType poolFormat;
    VTDecompressionSessionRef professionalSession;
    CMVideoFormatDescriptionRef professionalFormat;
    CVPixelBufferRef professionalImage;
    int64_t professionalTimestamp;
    int64_t professionalDuration;
    bool professionalDrained;
};

static bool valid_dimensions(int width, int height) {
    return width > 0 && height > 0 && width <= 8192 && height <= 8192 && (int64_t)width * height <= 16777216;
}

static int read_bytes(void *opaque, uint8_t *buffer, int count) {
    MDDecoder *decoder = opaque;
    if (count <= 0 || decoder->offset < 0 || decoder->offset >= decoder->size) return AVERROR_EOF;
    if (count > decoder->size - decoder->offset) count = (int)(decoder->size - decoder->offset);
    if (decoder->inputRead) count = FFMIN(count, MDMaximumInputReadBytes);
    ssize_t result;
    do {
        result = decoder->inputRead ? decoder->inputRead(decoder->inputContext, decoder->offset, buffer, count) : pread(decoder->fd, buffer, count, decoder->offset);
    } while (!decoder->inputRead && result < 0 && errno == EINTR);
    if (result < 0) return decoder->inputRead ? AVERROR(EIO) : AVERROR(errno);
    if (result > count) return AVERROR(EIO);
    if (result == 0) return AVERROR_EOF;
    decoder->offset += result;
    return (int)result;
}

static int64_t seek_bytes(void *opaque, int64_t offset, int whence) {
    MDDecoder *decoder = opaque;
    if (whence == AVSEEK_SIZE) return decoder->size;
    whence &= ~AVSEEK_FORCE;
    int64_t base;
    if (whence == SEEK_SET) base = 0;
    else if (whence == SEEK_CUR) base = decoder->offset;
    else if (whence == SEEK_END) base = decoder->size;
    else return AVERROR(EINVAL);
    int64_t result;
    if (__builtin_add_overflow(base, offset, &result) || result < 0 || result > decoder->size) return AVERROR(EINVAL);
    decoder->offset = result;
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

static bool supports_videotoolbox(const AVCodec *codec) {
    for (int index = 0; codec; index++) {
        const AVCodecHWConfig *config = avcodec_get_hw_config(codec, index);
        if (!config) break;
        if (config->device_type == AV_HWDEVICE_TYPE_VIDEOTOOLBOX && config->pix_fmt == AV_PIX_FMT_VIDEOTOOLBOX && (config->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX)) return true;
    }
    return false;
}

static const AVCodec *select_decoder(enum AVCodecID id, bool hardware, bool av1HardwareSupported) {
    if (id == AV_CODEC_ID_AV1) {
        const AVCodec *native = avcodec_find_decoder_by_name("av1");
        if (hardware && av1HardwareSupported && supports_videotoolbox(native)) return native;
        return avcodec_find_decoder_by_name("libdav1d");
    }
    return avcodec_find_decoder(id);
}

static bool supports_av1_hardware(void) {
    if (__builtin_available(macOS 14.0, *)) return VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1);
    return false;
}

static enum AVPixelFormat hardware_format(AVCodecContext *codec, const enum AVPixelFormat *formats) {
    const AVPixFmtDescriptor *description = av_pix_fmt_desc_get(codec->sw_pix_fmt);
    if (description && (description->log2_chroma_w == 0 || description->log2_chroma_h == 0)) {
        for (const enum AVPixelFormat *format = formats; *format != AV_PIX_FMT_NONE; format++) {
            const AVPixFmtDescriptor *candidate = av_pix_fmt_desc_get(*format);
            if (candidate && !(candidate->flags & AV_PIX_FMT_FLAG_HWACCEL)) return *format;
        }
    }
    for (const enum AVPixelFormat *format = formats; *format != AV_PIX_FMT_NONE; format++) {
        if (*format == AV_PIX_FMT_VIDEOTOOLBOX) return *format;
    }
    return formats[0];
}

static void enter_execution(MDDecoder *decoder) {
    if (decoder->enterExecution && (decoder->preparingHardware || decoder->professionalSession || (decoder->codec && decoder->codec->hw_device_ctx))) {
        decoder->executionActive = true;
        decoder->enterExecution(decoder->executionContext);
    }
}

static void leave_execution(MDDecoder *decoder) {
    if (decoder->executionActive) {
        decoder->leaveExecution(decoder->executionContext);
        decoder->executionActive = false;
    }
}

static void set_execution_callbacks(MDDecoder *decoder, void *context, MDExecutionCallback enter, MDExecutionCallback leave) {
    if (!decoder) return;
    decoder->executionContext = context;
    decoder->enterExecution = enter;
    decoder->leaveExecution = leave;
}

static CMVideoCodecType professional_codec_type(const AVCodecParameters *parameters) {
    if (parameters->codec_id != AV_CODEC_ID_PRORES) return 0;
    uint32_t tag = parameters->codec_tag;
    CMVideoCodecType type = (CMVideoCodecType)((tag & 0xff) << 24 | ((tag >> 8) & 0xff) << 16 | ((tag >> 16) & 0xff) << 8 | ((tag >> 24) & 0xff));
    switch (type) {
        case kCMVideoCodecType_AppleProRes422Proxy:
        case kCMVideoCodecType_AppleProRes422LT:
        case kCMVideoCodecType_AppleProRes422:
        case kCMVideoCodecType_AppleProRes422HQ:
        case kCMVideoCodecType_AppleProRes4444:
        case kCMVideoCodecType_AppleProRes4444XQ:
            return type;
        default:
            return 0;
    }
}

static bool decodes_professionally(const MDDecoder *decoder, const AVStream *stream) {
    return decoder->video && !decoder->thumbnailInput && professional_codec_type(stream->codecpar) != 0;
}

static void professional_output(void *context, void *frameContext, OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef image, CMTime timestamp, CMTime duration) {
    (void)frameContext;
    (void)timestamp;
    (void)duration;
    MDDecoder *decoder = context;
    if (decoder->professionalImage) CVPixelBufferRelease(decoder->professionalImage);
    decoder->professionalImage = status == noErr && image && !(flags & kVTDecodeInfo_FrameDropped) && CFGetTypeID(image) == CVPixelBufferGetTypeID() ? CVPixelBufferRetain(image) : NULL;
}

static void close_professional(MDDecoder *decoder) {
    if (decoder->professionalSession) {
        VTDecompressionSessionInvalidate(decoder->professionalSession);
        CFRelease(decoder->professionalSession);
        decoder->professionalSession = NULL;
    }
    if (decoder->professionalFormat) CFRelease(decoder->professionalFormat);
    decoder->professionalFormat = NULL;
    if (decoder->professionalImage) CVPixelBufferRelease(decoder->professionalImage);
    decoder->professionalImage = NULL;
}

static bool professional_high_definition(const AVCodecParameters *parameters) {
    return parameters->width > 704 || parameters->height > 576;
}

static int professional_matrix(const AVCodecParameters *parameters) {
    if (parameters->color_space == AVCOL_SPC_BT2020_NCL || parameters->color_space == AVCOL_SPC_BT2020_CL) return 3;
    if (parameters->color_space == AVCOL_SPC_BT709) return 2;
    if (parameters->color_space == AVCOL_SPC_UNSPECIFIED) return professional_high_definition(parameters) ? 2 : 1;
    return 1;
}

static int professional_primaries(const AVCodecParameters *parameters) {
    if (parameters->color_primaries == AVCOL_PRI_BT2020) return 3;
    if (parameters->color_primaries == AVCOL_PRI_SMPTE170M) return 2;
    if (parameters->color_primaries == AVCOL_PRI_UNSPECIFIED) return professional_high_definition(parameters) ? 1 : 2;
    return 1;
}

static CFDictionaryRef professional_extensions(const AVCodecParameters *parameters) {
    CFStringRef matrices[] = {kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVImageBufferYCbCrMatrix_ITU_R_2020};
    CFStringRef primaries[] = {kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferColorPrimaries_SMPTE_C, kCVImageBufferColorPrimaries_ITU_R_2020};
    CFStringRef transfer = kCVImageBufferTransferFunction_ITU_R_709_2;
    if (parameters->color_trc == AVCOL_TRC_SMPTE2084) transfer = kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ;
    else if (parameters->color_trc == AVCOL_TRC_ARIB_STD_B67) transfer = kCVImageBufferTransferFunction_ITU_R_2100_HLG;
    const AVPixFmtDescriptor *pixels = av_pix_fmt_desc_get(parameters->format);
    int depth = pixels && (pixels->flags & AV_PIX_FMT_FLAG_ALPHA) ? 32 : 24;
    CFNumberRef depthNumber = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &depth);
    if (!depthNumber) return NULL;
    const void *keys[] = {kCMFormatDescriptionExtension_YCbCrMatrix, kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction, kCMFormatDescriptionExtension_Depth};
    const void *values[] = {matrices[professional_matrix(parameters) - 1], primaries[professional_primaries(parameters) - 1], transfer, depthNumber};
    CFDictionaryRef extensions = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 4, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(depthNumber);
    return extensions;
}

static bool open_professional(MDDecoder *decoder, const AVStream *stream) {
    const AVCodecParameters *parameters = stream->codecpar;
    CMVideoCodecType type = professional_codec_type(parameters);
    if (!type || !valid_dimensions(parameters->width, parameters->height)) return false;
    CFDictionaryRef extensions = professional_extensions(parameters);
    OSStatus described = extensions ? CMVideoFormatDescriptionCreate(kCFAllocatorDefault, type, parameters->width, parameters->height, extensions, &decoder->professionalFormat) : kCMFormatDescriptionError_AllocationFailed;
    if (extensions) CFRelease(extensions);
    if (described != noErr) return false;
    const AVPixFmtDescriptor *pixels = av_pix_fmt_desc_get(parameters->format);
    OSType output = pixels && (pixels->flags & AV_PIX_FMT_FLAG_ALPHA) ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
    CFNumberRef format = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &output);
    CFDictionaryRef surface = CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *attributeKeys[] = {kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferIOSurfacePropertiesKey};
    const void *attributeValues[] = {format, surface};
    CFDictionaryRef attributes = format && surface ? CFDictionaryCreate(kCFAllocatorDefault, attributeKeys, attributeValues, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks) : NULL;
    const void *specificationKeys[] = {kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder};
    const void *specificationValues[] = {kCFBooleanTrue};
    CFDictionaryRef specification = CFDictionaryCreate(kCFAllocatorDefault, specificationKeys, specificationValues, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    VTDecompressionOutputCallbackRecord callback = {professional_output, decoder};
    OSStatus status = attributes && specification ? VTDecompressionSessionCreate(kCFAllocatorDefault, decoder->professionalFormat, specification, attributes, &callback, &decoder->professionalSession) : kVTParameterErr;
    if (format) CFRelease(format);
    if (surface) CFRelease(surface);
    if (attributes) CFRelease(attributes);
    if (specification) CFRelease(specification);
    if (status != noErr || !decoder->professionalSession) {
        decoder->professionalSession = NULL;
        close_professional(decoder);
        return false;
    }
    return true;
}

static int professional_send(MDDecoder *decoder, const AVPacket *packet) {
    if (!packet) {
        decoder->professionalDrained = true;
        return 0;
    }
    if (packet->size <= 0 || (packet->flags & AV_PKT_FLAG_DISCARD)) return 0;
    CMBlockBufferRef block = NULL;
    if (CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, NULL, packet->size, kCFAllocatorDefault, NULL, 0, packet->size, kCMBlockBufferAssureMemoryNowFlag, &block) != kCMBlockBufferNoErr || !block) return AVERROR(ENOMEM);
    if (CMBlockBufferReplaceDataBytes(packet->data, block, 0, packet->size) != kCMBlockBufferNoErr) {
        CFRelease(block);
        return AVERROR(ENOMEM);
    }
    size_t sampleSize = packet->size;
    CMSampleBufferRef sample = NULL;
    OSStatus status = CMSampleBufferCreateReady(kCFAllocatorDefault, block, decoder->professionalFormat, 1, 0, NULL, 1, &sampleSize, &sample);
    CFRelease(block);
    if (status != noErr || !sample) return AVERROR(ENOMEM);
    decoder->professionalTimestamp = packet->pts != AV_NOPTS_VALUE ? packet->pts : packet->dts;
    decoder->professionalDuration = packet->duration;
    if (decoder->professionalImage) CVPixelBufferRelease(decoder->professionalImage);
    decoder->professionalImage = NULL;
    VTDecodeInfoFlags flags = 0;
    status = VTDecompressionSessionDecodeFrame(decoder->professionalSession, sample, 0, NULL, &flags);
    if (status == noErr) status = VTDecompressionSessionWaitForAsynchronousFrames(decoder->professionalSession);
    CFRelease(sample);
    return status == noErr ? 0 : AVERROR_INVALIDDATA;
}

static void release_professional_image(void *opaque, uint8_t *data) {
    (void)data;
    CVPixelBufferRelease((CVPixelBufferRef)opaque);
}

static int professional_receive(MDDecoder *decoder) {
    if (!decoder->professionalImage) return decoder->professionalDrained ? AVERROR_EOF : AVERROR(EAGAIN);
    CVPixelBufferRef image = decoder->professionalImage;
    decoder->professionalImage = NULL;
    av_frame_unref(decoder->frame);
    AVBufferRef *reference = av_buffer_create((uint8_t *)image, 1, release_professional_image, image, AV_BUFFER_FLAG_READONLY);
    if (!reference) {
        CVPixelBufferRelease(image);
        return AVERROR(ENOMEM);
    }
    const AVCodecParameters *parameters = decoder->format->streams[decoder->stream]->codecpar;
    AVFrame *frame = decoder->frame;
    frame->buf[0] = reference;
    frame->data[3] = (uint8_t *)image;
    frame->format = AV_PIX_FMT_VIDEOTOOLBOX;
    frame->width = (int)CVPixelBufferGetWidth(image);
    frame->height = (int)CVPixelBufferGetHeight(image);
    frame->pts = decoder->professionalTimestamp;
    frame->best_effort_timestamp = decoder->professionalTimestamp;
    frame->duration = decoder->professionalDuration;
    frame->colorspace = parameters->color_space;
    frame->color_primaries = parameters->color_primaries;
    frame->color_trc = parameters->color_trc;
    frame->color_range = parameters->color_range;
    return 0;
}

static void releaseOutputPool(MDDecoder *decoder) {
    if (decoder->pool) CVPixelBufferPoolRelease(decoder->pool);
    decoder->pool = NULL;
    if (decoder->poolReuseLimits) CFRelease(decoder->poolReuseLimits);
    decoder->poolReuseLimits = NULL;
    for (int index = 0; index < decoder->poolSurfaceCount; index++) {
        if (decoder->releaseOutput) decoder->releaseOutput(decoder->budgetContext, decoder->poolSurfaces[index]);
    }
    decoder->poolSurfaceCount = 0;
}

void MDDecoderSetOutputBudget(MDDecoder *decoder, void *context, MDOutputReserve reserve, MDOutputRelease release) {
    if (!decoder || decoder->pool) return;
    decoder->budgetContext = context;
    decoder->reserveOutput = reserve;
    decoder->releaseOutput = release;
}

int64_t MDDecoderResidentBytes(void) {
    mach_task_basic_info_data_t info;
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return INT64_MAX;
    return info.resident_size > INT64_MAX ? INT64_MAX : (int64_t)info.resident_size;
}

void MDDecoderReclaimMemory(void) {
    malloc_zone_pressure_relief(NULL, 0);
}

void MDDecoderClose(MDDecoder *decoder) {
    if (!decoder) return;
    releaseOutputPool(decoder);
    if (decoder->poolLimits) CFRelease(decoder->poolLimits);
    swr_free(&decoder->resampler);
    av_channel_layout_uninit(&decoder->resamplerLayout);
    av_free(decoder->audio);
    av_frame_free(&decoder->softwareFrame);
    av_frame_free(&decoder->downsampledFrame);
    av_frame_free(&decoder->frame);
    av_packet_free(&decoder->packet);
    enter_execution(decoder);
    close_professional(decoder);
    avcodec_free_context(&decoder->codec);
    leave_execution(decoder);
    avformat_close_input(&decoder->format);
    if (decoder->io) av_freep(&decoder->io->buffer);
    avio_context_free(&decoder->io);
    if (decoder->fd >= 0) close(decoder->fd);
    thumbnail_input_free(decoder->thumbnailInput);
    free(decoder);
}

typedef struct {
    int64_t software;
    int64_t hardware;
    int64_t output;
} MDWorkingEstimate;

static int64_t output_surface_bytes(const AVCodecParameters *parameters) {
    int64_t rowBytes = (parameters->width + 255) & ~255;
    int64_t rows = (parameters->height + 63) & ~63;
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(parameters->format);
    int64_t bytes = rowBytes * rows * 5 / 2;
    if (format && format->comp[0].depth > 8) bytes = rowBytes * rows * 3;
    else if (format && !(format->flags & AV_PIX_FMT_FLAG_ALPHA) && parameters->codec_id != AV_CODEC_ID_VP9) bytes = rowBytes * rows * 3 / 2;
    return bytes + 16384;
}

static MDWorkingEstimate working_estimate(const MDDecoder *decoder, const AVStream *stream) {
    if (!decoder->video) return (MDWorkingEstimate){ 8 * 1024 * 1024, 8 * 1024 * 1024, 0 };
    int padding = stream->codecpar->codec_id == AV_CODEC_ID_MPEG4 ? 128 : 0;
    int64_t alignedWidth = ((stream->codecpar->width + 63) & ~63) + padding;
    int64_t alignedHeight = ((stream->codecpar->height + 63) & ~63) + padding;
    int64_t pixels = alignedWidth * alignedHeight;
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(stream->codecpar->format);
    int64_t frameBytes = pixels * 32;
    if (stream->codecpar->codec_id == AV_CODEC_ID_VP9) {
        int64_t borderedPixels = (alignedWidth + 64) * (alignedHeight + 64);
        frameBytes = borderedPixels * 9 * 3;
    }
    if ((format && (format->comp[0].depth > 8 || format->log2_chroma_w == 0 || format->log2_chroma_h == 0)) || (stream->codecpar->codec_id == AV_CODEC_ID_VP9 && stream->codecpar->profile > 0)) frameBytes = (alignedWidth + 64) * (alignedHeight + 64) * 112;
    int64_t software = frameBytes + 2 * 1024 * 1024;
    int64_t hardware = pixels * (format && format->comp[0].depth > 8 ? 8 : 4) + 2 * 1024 * 1024;
    return (MDWorkingEstimate){ software, hardware < software ? hardware : software, MDOutputHeadroomSurfaces * output_surface_bytes(stream->codecpar) };
}

static bool reserve_working(MDDecoder *decoder, int64_t bytes, int64_t outputBytes) {
    MDReservingOutputBytes = outputBytes;
    bool accepted = decoder->reserveWorking(decoder->budgetContext, bytes);
    MDReservingOutputBytes = 0;
    return accepted;
}

static bool open_stream_codec(MDDecoder *decoder, AVStream *stream, bool hardware, bool av1HardwareSupported) {
    int padding = stream->codecpar->codec_id == AV_CODEC_ID_MPEG4 ? 128 : 0;
    int64_t alignedWidth = ((stream->codecpar->width + 63) & ~63) + padding;
    int64_t alignedHeight = ((stream->codecpar->height + 63) & ~63) + padding;
    MDWorkingEstimate estimate = working_estimate(decoder, stream);
    decoder->workingHardware = false;
    bool professional = decodes_professionally(decoder, stream);
    if (decoder->reserveWorking && !reserve_working(decoder, professional ? estimate.hardware : estimate.software, 0)) return false;
    const AVCodec *codec = select_decoder(stream->codecpar->codec_id, hardware, av1HardwareSupported);
    for (int attempt = 0; codec && attempt < 2; attempt++) {
        bool requiresHardware = codec->id == AV_CODEC_ID_AV1 && strcmp(codec->name, "av1") == 0;
        const AVCodec *fallback = requiresHardware ? avcodec_find_decoder_by_name("libdav1d") : NULL;
        decoder->codec = avcodec_alloc_context3(codec);
        if (!decoder->codec) return false;
        int result = avcodec_parameters_to_context(decoder->codec, stream->codecpar);
        if (result >= 0) {
            decoder->codec->max_pixels = decoder->thumbnailInput ? decoder->thumbnailInput->maximumPixels : (decoder->reserveWorking && decoder->video ? alignedWidth * alignedHeight : 16777216);
            decoder->codec->max_samples = 65536 * 64;
            decoder->codec->thread_count = 1;
            decoder->codec->thread_type = 0;
            if (decoder->video) decoder->codec->pkt_timebase = stream->time_base;
            if (decoder->video && hardware && supports_videotoolbox(codec)) {
                decoder->preparingHardware = true;
                enter_execution(decoder);
                int hardwareResult = av_hwdevice_ctx_create(&decoder->codec->hw_device_ctx, AV_HWDEVICE_TYPE_VIDEOTOOLBOX, NULL, NULL, 0);
                if (hardwareResult >= 0) decoder->codec->get_format = hardware_format;
                else av_buffer_unref(&decoder->codec->hw_device_ctx);
                leave_execution(decoder);
                decoder->preparingHardware = false;
            }
            if (requiresHardware && !decoder->codec->hw_device_ctx) {
                result = AVERROR(ENOSYS);
            } else {
                enter_execution(decoder);
                result = avcodec_open2(decoder->codec, codec, NULL);
                leave_execution(decoder);
            }
        }
        if (result >= 0 && professional) {
            decoder->preparingHardware = true;
            enter_execution(decoder);
            bool opened = open_professional(decoder, stream);
            leave_execution(decoder);
            decoder->preparingHardware = false;
            if (!opened) result = AVERROR(ENOSYS);
        }
        if (result >= 0) {
            decoder->softwareWorkingBytes = professional ? estimate.hardware : estimate.software;
            decoder->outputHeadroomBytes = estimate.output;
            const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(stream->codecpar->format);
            bool subsampled = !format || (format->log2_chroma_w > 0 && format->log2_chroma_h > 0);
            if (decoder->reserveWorking && decoder->video) {
                decoder->workingHardware = decoder->codec->hw_device_ctx && subsampled && estimate.hardware < estimate.software;
                int64_t working = decoder->workingHardware ? estimate.hardware : decoder->softwareWorkingBytes;
                if (!reserve_working(decoder, working, estimate.output)) {
                    enter_execution(decoder);
                    close_professional(decoder);
                    avcodec_free_context(&decoder->codec);
                    leave_execution(decoder);
                    return false;
                }
            }
            return true;
        }
        enter_execution(decoder);
        avcodec_free_context(&decoder->codec);
        leave_execution(decoder);
        codec = fallback;
    }
    return false;
}

static bool header_has_stream_info(AVFormatContext *format) {
    if (!format->iformat || format->nb_streams != 1) return false;
    AVStream *stream = format->streams[0];
    const AVCodecParameters *parameters = stream->codecpar;
    if (strcmp(format->iformat->name, "matroska,webm") == 0 && parameters->codec_id == AV_CODEC_ID_VP9 && parameters->codec_type == AVMEDIA_TYPE_VIDEO &&
        stream->time_base.num > 0 && stream->time_base.den > 0 && format->duration > 0 && format->duration != AV_NOPTS_VALUE &&
        valid_dimensions(parameters->width, parameters->height) && stream->avg_frame_rate.num > 0 && stream->avg_frame_rate.den > 0 &&
        (stream->sample_aspect_ratio.num > 0 || parameters->sample_aspect_ratio.num > 0)) return true;
    if (stream->time_base.num <= 0 || stream->time_base.den <= 0 || parameters->extradata_size <= 0 || parameters->extradata_size > 1048576 || !parameters->extradata) return false;
    if (strcmp(format->iformat->name, "ogg") == 0 && parameters->codec_id == AV_CODEC_ID_OPUS && parameters->codec_type == AVMEDIA_TYPE_AUDIO && stream->duration > 0 && stream->duration != AV_NOPTS_VALUE && parameters->sample_rate == 48000 && parameters->ch_layout.nb_channels > 0 && parameters->ch_layout.nb_channels <= 64) {
        int64_t duration = av_rescale_q(stream->duration, stream->time_base, AV_TIME_BASE_Q);
        if (duration <= 0 || duration == INT64_MAX) return false;
        format->duration = duration;
        return true;
    }
    bool complete = strcmp(format->iformat->name, "mov,mp4,m4a,3gp,3g2,mj2") == 0 && stream->duration > 0 && stream->duration != AV_NOPTS_VALUE &&
        parameters->codec_type == AVMEDIA_TYPE_VIDEO && (parameters->codec_id == AV_CODEC_ID_MPEG4 || parameters->codec_id == AV_CODEC_ID_AV1) &&
        valid_dimensions(parameters->width, parameters->height) && stream->avg_frame_rate.num > 0 && stream->avg_frame_rate.den > 0 &&
        (stream->sample_aspect_ratio.num > 0 || parameters->sample_aspect_ratio.num > 0);
    if (!complete) return false;
    int64_t duration = av_rescale_q(stream->duration, stream->time_base, AV_TIME_BASE_Q);
    if (duration <= 0 || duration == INT64_MAX) return false;
    format->duration = duration;
    return true;
}

static MDDecoder *open_decoder(int fd, void *context, int64_t size, MDInputRead read, bool video, bool hardware, bool ignoreEditList, void *executionContext, MDExecutionCallback enter, MDExecutionCallback leave, bool thumbnail, MDThumbnailReserve reserve, void *budgetContext, MDWorkingReserve reserveWorking) {
    MDDecoder *decoder = calloc(1, sizeof(*decoder));
    if (!decoder) return NULL;
    decoder->fd = fd >= 0 ? fcntl(fd, F_DUPFD_CLOEXEC, 0) : -1;
    decoder->size = size;
    decoder->budgetContext = budgetContext;
    decoder->reserveWorking = reserveWorking;
#if defined(MEDIA_DECODE_LAB_FAULTS)
    static const char faultMarker[] = "MEDIA-LAB-SIGSEGV";
    static const char firstFrameMarker[] = "MEDIA-LAB-FRAME01";
    static const char hangMarker[] = "MEDIA-LAB-HANG001";
    char trailer[sizeof(faultMarker) - 1];
    if (size >= (int64_t)sizeof(trailer)) {
        int64_t offset = size - sizeof(trailer);
        int count = fd >= 0 ? (int)pread(fd, trailer, sizeof(trailer), offset) : (read ? read(context, offset, (uint8_t *)trailer, sizeof(trailer)) : -1);
        if (count == sizeof(trailer) && memcmp(trailer, faultMarker, sizeof(trailer)) == 0) decoder->labFaultCountdown = 4;
        if (count == sizeof(trailer) && memcmp(trailer, firstFrameMarker, sizeof(trailer)) == 0) decoder->labFaultCountdown = 1;
        if (count == sizeof(trailer) && memcmp(trailer, hangMarker, sizeof(trailer)) == 0) { decoder->labFaultCountdown = 1; decoder->labHang = true; }
    }
#endif
    decoder->inputContext = context;
    decoder->inputRead = read;
    if (thumbnail) {
        decoder->thumbnailInput = thumbnail_input_create(context, size, read);
        if (!decoder->thumbnailInput || !decoder->thumbnailInput->maximumPixels) goto failed;
        MDThumbnailInput *input = decoder->thumbnailInput;
        int64_t workingBytes = input->frameWorkingBytes + input->metadataBytes + input->indexBytes + (int64_t)(input->maximumPacketBytes ? input->maximumPacketBytes : MD_THUMBNAIL_PACKET_LIMIT) * 2 + 8 * 1024 * 1024;
        if (reserve && !reserve(context, workingBytes)) goto failed;
        decoder->inputContext = decoder->thumbnailInput;
        decoder->inputRead = thumbnail_input_read;
    }
    set_execution_callbacks(decoder, executionContext, enter, leave);
    decoder->video = video;
    decoder->stream = -1;
    decoder->resamplerFormat = AV_SAMPLE_FMT_NONE;
    decoder->nextAudioTimestamp = AV_NOPTS_VALUE;
    if (decoder->fd < 0 && !read) goto failed;
    decoder->format = avformat_alloc_context();
    uint8_t *buffer = av_malloc(65536);
    if (!decoder->format || !buffer) {
        av_free(buffer);
        goto failed;
    }
    decoder->io = avio_alloc_context(buffer, 65536, 0, decoder, read_bytes, NULL, seek_bytes);
    if (!decoder->io) {
        av_free(buffer);
        goto failed;
    }
    decoder->format->pb = decoder->io;
    decoder->format->flags |= AVFMT_FLAG_CUSTOM_IO;
    decoder->format->io_open = refuse_nested_io;
    decoder->format->max_streams = 32;
    AVDictionary *options = NULL;
    av_dict_set(&options, "protocol_whitelist", "", 0);
    if (ignoreEditList) av_dict_set(&options, "ignore_editlist", "1", 0);
    if (thumbnail) {
        av_dict_set(&options, "use_mfra_for", "0", 0);
    }
    int result = avformat_open_input(&decoder->format, NULL, thumbnail ? av_find_input_format("mov") : NULL, &options);
    av_dict_free(&options);
    if (result < 0) goto failed;
    if (!thumbnail && decoder->reserveWorking) {
        for (unsigned int index = 0; index < decoder->format->nb_streams; index++) {
            AVStream *stream = decoder->format->streams[index];
            if (stream->codecpar->codec_type != (video ? AVMEDIA_TYPE_VIDEO : AVMEDIA_TYPE_AUDIO) || (stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) continue;
            if (video && !valid_dimensions(stream->codecpar->width, stream->codecpar->height)) continue;
            MDWorkingEstimate estimate = working_estimate(decoder, stream);
            if (!reserve_working(decoder, estimate.software, 0)) goto failed;
            break;
        }
    }
    if (!thumbnail && !header_has_stream_info(decoder->format)) {
        AVDictionary *probeOptions[32] = {0};
        for (unsigned int index = 0; index < decoder->format->nb_streams && index < 32; index++) {
            av_dict_set(&probeOptions[index], "threads", "1", 0);
            av_dict_set(&probeOptions[index], "thread_type", "0", 0);
        }
        result = avformat_find_stream_info(decoder->format, probeOptions);
        for (int index = 0; index < 32; index++) av_dict_free(&probeOptions[index]);
        if (result < 0) goto failed;
    }
    bool foundTrack = false;
    for (unsigned int index = 0; index < decoder->format->nb_streams; index++) {
        AVStream *stream = decoder->format->streams[index];
        if (stream->codecpar->codec_type != (video ? AVMEDIA_TYPE_VIDEO : AVMEDIA_TYPE_AUDIO) || (stream->disposition & AV_DISPOSITION_ATTACHED_PIC)) continue;
        foundTrack = true;
        if (stream->time_base.num <= 0 || stream->time_base.den <= 0 || stream->codecpar->extradata_size > 1048576) continue;
        if (video && !valid_dimensions(stream->codecpar->width, stream->codecpar->height) && !(thumbnail && stream->codecpar->width == 0 && stream->codecpar->height == 0)) continue;
        if (!video && (stream->codecpar->sample_rate < 8000 || stream->codecpar->sample_rate > 192000 || stream->codecpar->ch_layout.nb_channels < 1 || stream->codecpar->ch_layout.nb_channels > 64)) continue;
        if (!open_stream_codec(decoder, stream, hardware, video && hardware && stream->codecpar->codec_id == AV_CODEC_ID_AV1 && supports_av1_hardware())) continue;
        decoder->stream = (int)index;
        if (thumbnail) {
            for (unsigned int other = 0; other < decoder->format->nb_streams; other++) {
                decoder->format->streams[other]->discard = other == index ? AVDISCARD_DEFAULT : AVDISCARD_ALL;
            }
        }
        decoder->info.width = video ? decoder->codec->width : 0;
        decoder->info.height = video ? decoder->codec->height : 0;
        decoder->info.sampleRate = video ? 0 : 44100;
        decoder->info.channels = video ? 0 : 2;
        decoder->info.duration = decoder->format->duration == AV_NOPTS_VALUE ? 0 : decoder->format->duration;
        decoder->info.durationTimescale = AV_TIME_BASE;
        AVRational rate = stream->avg_frame_rate.num != 0 && stream->avg_frame_rate.den != 0 ? stream->avg_frame_rate : stream->r_frame_rate;
        decoder->info.frameRate = video ? (rate.num != 0 && rate.den != 0 ? av_q2d(rate) : 1.0 / 24.0) : 0;
        AVRational aspect = av_guess_sample_aspect_ratio(decoder->format, stream, NULL);
        decoder->info.sampleAspectRatio = aspect.num > 0 && aspect.den > 0 ? av_q2d(aspect) : 1.0;
        decoder->info.transformA = 1;
        decoder->info.transformD = 1;
        const AVPacketSideData *matrix = av_packet_side_data_get(stream->codecpar->coded_side_data, stream->codecpar->nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX);
        if (matrix && matrix->size >= 9 * sizeof(int32_t)) {
            const int32_t *values = (const int32_t *)matrix->data;
            decoder->info.transformA = values[0] / 65536.0;
            decoder->info.transformB = values[1] / 65536.0;
            decoder->info.transformC = values[3] / 65536.0;
            decoder->info.transformD = values[4] / 65536.0;
            decoder->info.transformTX = values[6] / 65536.0;
            decoder->info.transformTY = values[7] / 65536.0;
            if (values[2] != 0 || values[5] != 0 || values[8] != 1073741824) decoder->info.transformA = NAN;
            double angle = -av_display_rotation_get(values) * (3.14159265358979323846 / 180.0);
            decoder->info.rotationRadians = isfinite(angle) ? angle : 0;
        }
        break;
    }
    if (decoder->stream < 0) { MDMissingTrack = !foundTrack; goto failed; }
    decoder->packet = av_packet_alloc();
    decoder->frame = av_frame_alloc();
    decoder->softwareFrame = av_frame_alloc();
    if (!decoder->packet || !decoder->frame || !decoder->softwareFrame) goto failed;
    return decoder;
failed:
    MDDecoderClose(decoder);
    return NULL;
}

MDDecoder *MDDecoderOpen(int fd, bool video, bool hardware) {
    return MDDecoderOpenWithOptions(fd, video, hardware, false);
}

MDDecoder *MDDecoderOpenWithOptions(int fd, bool video, bool hardware, bool ignoreEditList) {
    MDMissingTrack = false;
    struct stat status;
    int flags = fcntl(fd, F_GETFL);
    if (flags < 0 || (flags & O_ACCMODE) != O_RDONLY || fstat(fd, &status) != 0 || !S_ISREG(status.st_mode) || status.st_size <= 0 || status.st_size > INT64_C(68719476736)) return NULL;
    return open_decoder(fd, NULL, status.st_size, NULL, video, hardware, ignoreEditList, NULL, NULL, NULL, false, NULL, NULL, NULL);
}

MDDecoder *MDDecoderOpenInput(void *context, int64_t size, MDInputRead read, bool video, bool hardware) {
    return MDDecoderOpenInputWithOptions(context, size, read, video, hardware, false);
}

MDDecoder *MDDecoderOpenInputWithOptions(void *context, int64_t size, MDInputRead read, bool video, bool hardware, bool ignoreEditList) {
    MDMissingTrack = false;
    if (!context || !read || size <= 0 || size > INT64_C(68719476736)) return NULL;
    return open_decoder(-1, context, size, read, video, hardware, ignoreEditList, NULL, NULL, NULL, false, NULL, NULL, NULL);
}

MDDecoder *MDDecoderOpenScoped(int fd, bool video, bool hardware, void *context, MDExecutionCallback enter, MDExecutionCallback leave) {
    return MDDecoderOpenScopedWithOptions(fd, video, hardware, false, context, enter, leave);
}

MDDecoder *MDDecoderOpenScopedWithOptions(int fd, bool video, bool hardware, bool ignoreEditList, void *context, MDExecutionCallback enter, MDExecutionCallback leave) {
    MDMissingTrack = false;
    struct stat status;
    int flags = fcntl(fd, F_GETFL);
    if (!enter || !leave || flags < 0 || (flags & O_ACCMODE) != O_RDONLY || fstat(fd, &status) != 0 || !S_ISREG(status.st_mode) || status.st_size <= 0 || status.st_size > INT64_C(68719476736)) return NULL;
    return open_decoder(fd, NULL, status.st_size, NULL, video, hardware, ignoreEditList, context, enter, leave, false, NULL, NULL, NULL);
}

MDDecoder *MDDecoderOpenInputScoped(void *context, int64_t size, MDInputRead read, bool video, bool hardware, void *executionContext, MDExecutionCallback enter, MDExecutionCallback leave) {
    return MDDecoderOpenInputScopedWithOptions(context, size, read, video, hardware, false, executionContext, enter, leave);
}

MDDecoder *MDDecoderOpenInputScopedWithOptions(void *context, int64_t size, MDInputRead read, bool video, bool hardware, bool ignoreEditList, void *executionContext, MDExecutionCallback enter, MDExecutionCallback leave) {
    MDMissingTrack = false;
    if (!context || !read || !enter || !leave || size <= 0 || size > INT64_C(68719476736)) return NULL;
    return open_decoder(-1, context, size, read, video, hardware, ignoreEditList, executionContext, enter, leave, false, NULL, NULL, NULL);
}

MDDecoder *MDDecoderOpenThumbnailInput(void *context, int64_t size, MDInputRead read) {
    return MDDecoderOpenThumbnailInputWithBudget(context, size, read, NULL);
}

MDDecoder *MDDecoderOpenThumbnailInputWithBudget(void *context, int64_t size, MDInputRead read, MDThumbnailReserve reserve) {
    MDMissingTrack = false;
    if (!context || !read || size <= 0 || size > INT64_C(68719476736)) return NULL;
    return open_decoder(-1, context, size, read, true, false, false, NULL, NULL, NULL, true, reserve, NULL, NULL);
}

MDDecoder *MDDecoderOpenWithBudget(int fd, bool video, bool hardware, bool ignoreEditList, void *context, MDWorkingReserve reserve) {
    MDMissingTrack = false;
    struct stat status;
    int flags = fcntl(fd, F_GETFL);
    if (!context || !reserve || flags < 0 || (flags & O_ACCMODE) != O_RDONLY || fstat(fd, &status) != 0 || !S_ISREG(status.st_mode) || status.st_size <= 0 || status.st_size > INT64_C(68719476736)) return NULL;
    return open_decoder(fd, NULL, status.st_size, NULL, video, hardware, ignoreEditList, NULL, NULL, NULL, false, NULL, context, reserve);
}

MDDecoder *MDDecoderOpenInputWithBudget(void *input, int64_t size, MDInputRead read, bool video, bool hardware, bool ignoreEditList, void *context, MDWorkingReserve reserve) {
    MDMissingTrack = false;
    if (!input || !read || !context || !reserve || size <= 0 || size > INT64_C(68719476736)) return NULL;
    return open_decoder(-1, input, size, read, video, hardware, ignoreEditList, NULL, NULL, NULL, false, NULL, context, reserve);
}

MDMediaInfo MDDecoderGetInfo(const MDDecoder *decoder) {
    return decoder ? decoder->info : (MDMediaInfo){0};
}

static CVPixelBufferRef pixel_buffer(MDDecoder *decoder, int width, int height, OSType format) {
    if (!valid_dimensions(width, height)) return NULL;
    if (decoder->thumbnailInput) {
        CVPixelBufferRef output = NULL;
        if (CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, NULL, &output) != kCVReturnSuccess) return NULL;
        return output;
    }
    if (!decoder->pool || decoder->poolWidth != width || decoder->poolHeight != height || decoder->poolFormat != format) {
        releaseOutputPool(decoder);
        CFMutableDictionaryRef attributes = CFDictionaryCreateMutable(kCFAllocatorDefault, 4, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFDictionaryRef surface = CFDictionaryCreate(kCFAllocatorDefault, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFNumberRef w = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &width);
        CFNumberRef h = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &height);
        CFNumberRef f = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &format);
        CFDictionarySetValue(attributes, kCVPixelBufferWidthKey, w);
        CFDictionarySetValue(attributes, kCVPixelBufferHeightKey, h);
        CFDictionarySetValue(attributes, kCVPixelBufferPixelFormatTypeKey, f);
        CFDictionarySetValue(attributes, kCVPixelBufferIOSurfacePropertiesKey, surface);
        CVReturn result = CVPixelBufferPoolCreate(kCFAllocatorDefault, NULL, attributes, &decoder->pool);
        CFRelease(w);
        CFRelease(h);
        CFRelease(f);
        CFRelease(surface);
        CFRelease(attributes);
        if (result != kCVReturnSuccess) return NULL;
        decoder->poolWidth = width;
        decoder->poolHeight = height;
        decoder->poolFormat = format;
    }
    CVPixelBufferRef output = NULL;
    if (!decoder->poolLimits) {
        int maximumBuffers = 16;
        CFNumberRef maximum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &maximumBuffers);
        const void *keys[] = {kCVPixelBufferPoolAllocationThresholdKey};
        const void *values[] = {maximum};
        decoder->poolLimits = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFRelease(maximum);
    }
    if (decoder->reserveOutput && !decoder->poolReuseLimits) {
        int maximumBuffers = 0;
        CFNumberRef maximum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &maximumBuffers);
        const void *keys[] = { kCVPixelBufferPoolAllocationThresholdKey };
        const void *values[] = { maximum };
        decoder->poolReuseLimits = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFRelease(maximum);
    }
    CVReturn result = kCVReturnWouldExceedAllocationThreshold;
    bool reservedAllocation = false;
    if (decoder->reserveOutput && decoder->poolReuseLimits) {
        result = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, decoder->pool, decoder->poolReuseLimits, &output);
    }
    if (result == kCVReturnWouldExceedAllocationThreshold) {
        if (decoder->reserveOutput) {
            int64_t rowBytes = (width + 255) & ~255;
            int64_t rows = (height + 63) & ~63;
            int64_t allocationBytes = rowBytes * rows * 4;
            if (format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) allocationBytes = rowBytes * rows * 3 / 2;
            else if (format == kCVPixelFormatType_420YpCbCr8VideoRange_8A_TriPlanar) allocationBytes = rowBytes * rows * 5 / 2;
            else if (format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange) allocationBytes = rowBytes * rows * 3;
            allocationBytes += 16384;
            if (!decoder->reserveOutput(decoder->budgetContext, 0, allocationBytes)) {
                decoder->outputBackpressure = true;
                return NULL;
            }
            reservedAllocation = true;
        }
        result = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, decoder->pool, decoder->poolLimits, &output);
    }
    if (result != kCVReturnSuccess) {
        if (reservedAllocation && decoder->releaseOutput) decoder->releaseOutput(decoder->budgetContext, 0);
        decoder->outputBackpressure = result == kCVReturnWouldExceedAllocationThreshold;
        return NULL;
    }
    if (decoder->reserveOutput) {
        IOSurfaceRef surface = CVPixelBufferGetIOSurface(output);
        uint32_t identifier = surface ? IOSurfaceGetID(surface) : 0;
        bool known = false;
        for (int index = 0; index < decoder->poolSurfaceCount; index++) known |= decoder->poolSurfaces[index] == identifier;
        if (!known) {
            if (!identifier || decoder->poolSurfaceCount >= 16 || !decoder->reserveOutput(decoder->budgetContext, identifier, IOSurfaceGetAllocSize(surface))) {
                CVPixelBufferRelease(output);
                if (reservedAllocation && decoder->releaseOutput) decoder->releaseOutput(decoder->budgetContext, 0);
                releaseOutputPool(decoder);
                decoder->outputBackpressure = true;
                return NULL;
            }
            decoder->poolSurfaces[decoder->poolSurfaceCount++] = identifier;
        } else if (reservedAllocation && decoder->releaseOutput) {
            decoder->releaseOutput(decoder->budgetContext, 0);
        }
    }
    return output;
}

static void attach_color(CVPixelBufferRef buffer, const AVFrame *frame) {
    CFStringRef matrix = frame->colorspace == AVCOL_SPC_BT709 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4;
    if (frame->colorspace == AVCOL_SPC_BT2020_NCL || frame->colorspace == AVCOL_SPC_BT2020_CL) matrix = kCVImageBufferYCbCrMatrix_ITU_R_2020;
    CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, matrix, kCVAttachmentMode_ShouldPropagate);
    CFStringRef primaries = kCVImageBufferColorPrimaries_ITU_R_709_2;
    if (frame->color_primaries == AVCOL_PRI_BT2020) primaries = kCVImageBufferColorPrimaries_ITU_R_2020;
    else if (frame->color_primaries == AVCOL_PRI_SMPTE170M) primaries = kCVImageBufferColorPrimaries_SMPTE_C;
    CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, primaries, kCVAttachmentMode_ShouldPropagate);
    CFStringRef transfer = kCVImageBufferTransferFunction_ITU_R_709_2;
    if (frame->color_trc == AVCOL_TRC_SMPTE2084) transfer = kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ;
    else if (frame->color_trc == AVCOL_TRC_ARIB_STD_B67) transfer = kCVImageBufferTransferFunction_ITU_R_2100_HLG;
    else if (frame->color_trc == AVCOL_TRC_IEC61966_2_1) transfer = kCVImageBufferTransferFunction_sRGB;
    CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, transfer, kCVAttachmentMode_ShouldPropagate);
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static bool has_color_matrix(CVPixelBufferRef buffer) {
    return CVBufferGetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, NULL) != NULL;
}
#pragma clang diagnostic pop

static void attach_thumbnail_color(CVPixelBufferRef buffer, const AVFrame *frame) {
    CFStringRef chroma = NULL;
    switch (frame->chroma_location) {
        case AVCHROMA_LOC_LEFT: chroma = kCVImageBufferChromaLocation_Left; break;
        case AVCHROMA_LOC_CENTER: chroma = kCVImageBufferChromaLocation_Center; break;
        case AVCHROMA_LOC_TOPLEFT: chroma = kCVImageBufferChromaLocation_TopLeft; break;
        case AVCHROMA_LOC_TOP: chroma = kCVImageBufferChromaLocation_Top; break;
        case AVCHROMA_LOC_BOTTOMLEFT: chroma = kCVImageBufferChromaLocation_BottomLeft; break;
        case AVCHROMA_LOC_BOTTOM: chroma = kCVImageBufferChromaLocation_Bottom; break;
        default: break;
    }
    if (chroma) {
        CVBufferSetAttachment(buffer, kCVImageBufferChromaLocationTopFieldKey, chroma, kCVAttachmentMode_ShouldPropagate);
        CVBufferSetAttachment(buffer, kCVImageBufferChromaLocationBottomFieldKey, chroma, kCVAttachmentMode_ShouldPropagate);
    }
    CFStringRef matrix = NULL;
    if (frame->colorspace == AVCOL_SPC_BT709) matrix = kCVImageBufferYCbCrMatrix_ITU_R_709_2;
    else if (frame->colorspace == AVCOL_SPC_BT2020_NCL || frame->colorspace == AVCOL_SPC_BT2020_CL) matrix = kCVImageBufferYCbCrMatrix_ITU_R_2020;
    else if (frame->colorspace == AVCOL_SPC_SMPTE170M || frame->colorspace == AVCOL_SPC_BT470BG) matrix = kCVImageBufferYCbCrMatrix_ITU_R_601_4;
    else if (!has_color_matrix(buffer)) matrix = frame->width >= 1280 || frame->height > 576 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4;
    if (matrix) CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, matrix, kCVAttachmentMode_ShouldPropagate);
    CFStringRef primaries = NULL;
    if (frame->color_primaries == AVCOL_PRI_BT709) primaries = kCVImageBufferColorPrimaries_ITU_R_709_2;
    else if (frame->color_primaries == AVCOL_PRI_BT2020) primaries = kCVImageBufferColorPrimaries_ITU_R_2020;
    else if (frame->color_primaries == AVCOL_PRI_SMPTE170M) primaries = kCVImageBufferColorPrimaries_SMPTE_C;
    if (primaries) CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, primaries, kCVAttachmentMode_ShouldPropagate);
    CFStringRef transfer = NULL;
    if (frame->color_trc == AVCOL_TRC_BT709) transfer = kCVImageBufferTransferFunction_ITU_R_709_2;
    else if (frame->color_trc == AVCOL_TRC_SMPTE2084) transfer = kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ;
    else if (frame->color_trc == AVCOL_TRC_ARIB_STD_B67) transfer = kCVImageBufferTransferFunction_ITU_R_2100_HLG;
    else if (frame->color_trc == AVCOL_TRC_IEC61966_2_1) transfer = kCVImageBufferTransferFunction_sRGB;
    if (transfer) CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, transfer, kCVAttachmentMode_ShouldPropagate);
}

static bool copy_plane(CVPixelBufferRef output, size_t plane, const uint8_t *source, int stride, int rowBytes, int rows) {
    if (!source || stride < rowBytes || rows < 1 || CVPixelBufferGetHeightOfPlane(output, plane) < (size_t)rows || CVPixelBufferGetBytesPerRowOfPlane(output, plane) < (size_t)rowBytes) return false;
    uint8_t *destination = CVPixelBufferGetBaseAddressOfPlane(output, plane);
    size_t destinationStride = CVPixelBufferGetBytesPerRowOfPlane(output, plane);
    for (int row = 0; row < rows; row++) memcpy(destination + row * destinationStride, source + (size_t)row * stride, rowBytes);
    return true;
}

static AVFrame *planar_frame_for_420(MDDecoder *decoder, AVFrame *frame) {
    bool alpha = frame->format == AV_PIX_FMT_YUVA422P || frame->format == AV_PIX_FMT_YUVA444P;
    bool fullWidth = frame->format == AV_PIX_FMT_YUV444P || frame->format == AV_PIX_FMT_YUVJ444P || frame->format == AV_PIX_FMT_YUVA444P;
    if (!alpha && !fullWidth && frame->format != AV_PIX_FMT_YUV422P && frame->format != AV_PIX_FMT_YUVJ422P) return frame;
    if (!valid_dimensions(frame->width, frame->height)) return NULL;
    int chromaWidth = (frame->width + 1) / 2;
    int chromaHeight = (frame->height + 1) / 2;
    int sourceChromaWidth = fullWidth ? frame->width : chromaWidth;
    for (int plane = 0; plane < (alpha ? 4 : 3); plane++) {
        int width = plane == 1 || plane == 2 ? sourceChromaWidth : frame->width;
        if (!frame->data[plane] || frame->linesize[plane] < width) return NULL;
    }
    enum AVPixelFormat format = alpha ? AV_PIX_FMT_YUVA420P : AV_PIX_FMT_YUV420P;
    AVFrame *target = decoder->downsampledFrame;
    if (!target || target->width != frame->width || target->height != frame->height || target->format != format) {
        av_frame_free(&decoder->downsampledFrame);
        target = decoder->downsampledFrame = av_frame_alloc();
        if (!target) return NULL;
        target->width = frame->width;
        target->height = frame->height;
        target->format = format;
        if (av_frame_get_buffer(target, 32) < 0) {
            av_frame_free(&decoder->downsampledFrame);
            return NULL;
        }
    }
    for (int plane = 0; plane < (alpha ? 4 : 1); plane += 3) {
        for (int row = 0; row < frame->height; row++) memcpy(target->data[plane] + (size_t)row * target->linesize[plane], frame->data[plane] + (size_t)row * frame->linesize[plane], frame->width);
    }
    for (int plane = 1; plane <= 2; plane++) {
        vImage_Buffer source = {frame->data[plane], frame->height, sourceChromaWidth, (size_t)frame->linesize[plane]};
        vImage_Buffer destination = {target->data[plane], chromaHeight, chromaWidth, (size_t)target->linesize[plane]};
        if (vImageScale_Planar8(&source, &destination, NULL, kvImageDoNotTile) != kvImageNoError) return NULL;
    }
    target->color_range = frame->format == AV_PIX_FMT_YUVJ422P || frame->format == AV_PIX_FMT_YUVJ444P ? AVCOL_RANGE_JPEG : frame->color_range;
    target->colorspace = frame->colorspace;
    target->color_primaries = frame->color_primaries;
    target->color_trc = frame->color_trc;
    return target;
}

static bool thumbnail_high_depth_format(int format) {
    return format == AV_PIX_FMT_YUV422P10LE || format == AV_PIX_FMT_YUV422P12LE || format == AV_PIX_FMT_YUV444P10LE || format == AV_PIX_FMT_YUV444P12LE ||
        format == AV_PIX_FMT_YUVA422P10LE || format == AV_PIX_FMT_YUVA422P12LE || format == AV_PIX_FMT_YUVA444P10LE || format == AV_PIX_FMT_YUVA444P12LE;
}

static bool copy_thumbnail_high_depth(CVPixelBufferRef output, const AVFrame *frame) {
    if (!thumbnail_high_depth_format(frame->format) || !valid_dimensions(frame->width, frame->height)) return false;
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(frame->format);
    bool packed422 = CVPixelBufferGetPixelFormatType(output) == kCVPixelFormatType_422YpCbCr16;
    if (!packed422 && CVPixelBufferGetPixelFormatType(output) != kCVPixelFormatType_4444AYpCbCr16) return false;
    if (packed422 && (format->nb_components != 3 || format->log2_chroma_w != 1)) return false;
    for (int plane = 0; plane < format->nb_components; plane++) {
        int width = (plane == 1 || plane == 2) ? AV_CEIL_RSHIFT(frame->width, format->log2_chroma_w) : frame->width;
        if (!frame->data[plane] || frame->linesize[plane] < width * 2) return false;
    }
    size_t rowBytes = packed422 ? (size_t)((frame->width + 1) / 2) * 8 : (size_t)frame->width * 8;
    if (CVPixelBufferGetWidth(output) != (size_t)frame->width || CVPixelBufferGetHeight(output) != (size_t)frame->height || CVPixelBufferGetBytesPerRow(output) < rowBytes || CVPixelBufferLockBaseAddress(output, 0) != kCVReturnSuccess) return false;
    uint8_t *base = CVPixelBufferGetBaseAddress(output);
    if (base) for (int row = 0; row < frame->height; row++) {
        uint16_t *destination = (uint16_t *)(base + (size_t)row * CVPixelBufferGetBytesPerRow(output));
        const uint16_t *y = (const uint16_t *)(frame->data[0] + (size_t)row * frame->linesize[0]);
        const uint16_t *cb = (const uint16_t *)(frame->data[1] + (size_t)row * frame->linesize[1]);
        const uint16_t *cr = (const uint16_t *)(frame->data[2] + (size_t)row * frame->linesize[2]);
        const uint16_t *alpha = format->nb_components == 4 ? (const uint16_t *)(frame->data[3] + (size_t)row * frame->linesize[3]) : NULL;
        int shift = 16 - format->comp[0].depth;
        for (int column = 0; column < frame->width; column += packed422 ? 2 : 1) {
            int chroma = column >> format->log2_chroma_w;
            if (packed422) {
                *destination++ = cb[chroma] << shift;
                *destination++ = y[column] << shift;
                *destination++ = cr[chroma] << shift;
                *destination++ = y[column + 1 < frame->width ? column + 1 : column] << shift;
            } else {
                *destination++ = alpha ? (uint32_t)alpha[column] * 65535 / ((1 << format->comp[3].depth) - 1) : 65535;
                *destination++ = y[column] << shift;
                *destination++ = cb[chroma] << shift;
                *destination++ = cr[chroma] << shift;
            }
        }
    }
    CVPixelBufferUnlockBaseAddress(output, 0);
    return base != NULL;
}

static CVPixelBufferRef convert_video(MDDecoder *decoder, AVFrame *frame) {
    if (!valid_dimensions(frame->width, frame->height)) return NULL;
    if (frame->format == AV_PIX_FMT_VIDEOTOOLBOX) {
        CVPixelBufferRef output = (CVPixelBufferRef)frame->data[3];
        if (output && CVPixelBufferGetIOSurface(output) && CVPixelBufferGetWidth(output) <= 8192 && CVPixelBufferGetHeight(output) <= 8192) {
            if (decoder->thumbnailInput) attach_thumbnail_color(output, frame);
            return CVPixelBufferRetain(output);
        }
        av_frame_unref(decoder->softwareFrame);
        enter_execution(decoder);
        int transferred = av_hwframe_transfer_data(decoder->softwareFrame, frame, 0);
        leave_execution(decoder);
        if (transferred < 0) return NULL;
        if (av_frame_copy_props(decoder->softwareFrame, frame) < 0) return NULL;
        frame = decoder->softwareFrame;
    }
    if (decoder->thumbnailInput && thumbnail_high_depth_format(frame->format)) {
        const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(frame->format);
        OSType pixelFormat = format->log2_chroma_w == 1 && format->nb_components == 3 ? kCVPixelFormatType_422YpCbCr16 : kCVPixelFormatType_4444AYpCbCr16;
        CVPixelBufferRef output = pixel_buffer(decoder, frame->width, frame->height, pixelFormat);
        if (!output) return NULL;
        if (!copy_thumbnail_high_depth(output, frame)) { CVPixelBufferRelease(output); return NULL; }
        attach_thumbnail_color(output, frame);
        return output;
    }
    frame = planar_frame_for_420(decoder, frame);
    if (!frame) return NULL;
    bool alpha = frame->format == AV_PIX_FMT_YUVA420P;
    bool tenBit = frame->format == AV_PIX_FMT_YUV420P10LE || frame->format == AV_PIX_FMT_P010LE;
    bool packed = frame->format == AV_PIX_FMT_NV12 || frame->format == AV_PIX_FMT_P010LE;
    bool full = frame->color_range == AVCOL_RANGE_JPEG || frame->format == AV_PIX_FMT_YUVJ420P;
    if (!alpha && !tenBit && !packed && frame->format != AV_PIX_FMT_YUV420P && frame->format != AV_PIX_FMT_YUVJ420P) return NULL;
    OSType format = alpha ? kCVPixelFormatType_420YpCbCr8VideoRange_8A_TriPlanar : (tenBit ? (full ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange) : (full ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange));
    CVPixelBufferRef output = pixel_buffer(decoder, frame->width, frame->height, format);
    if (!output) return NULL;
    if (CVPixelBufferLockBaseAddress(output, 0) != kCVReturnSuccess) {
        CVPixelBufferRelease(output);
        return NULL;
    }
    int width = frame->width;
    int height = frame->height;
    int chromaWidth = (width + 1) / 2;
    int chromaHeight = (height + 1) / 2;
    bool valid = CVPixelBufferGetPlaneCount(output) == (alpha ? 3u : 2u);
    int elementBytes = tenBit ? 2 : 1;
    if (!frame->data[0] || frame->linesize[0] < width * elementBytes) valid = false;
    if (valid && (!tenBit || packed)) valid = copy_plane(output, 0, frame->data[0], frame->linesize[0], width * elementBytes, height);
    if (valid && tenBit && !packed) {
        uint8_t *destination = CVPixelBufferGetBaseAddressOfPlane(output, 0);
        size_t stride = CVPixelBufferGetBytesPerRowOfPlane(output, 0);
        for (int row = 0; row < height; row++) {
            const uint16_t *source = (const uint16_t *)(frame->data[0] + (size_t)row * frame->linesize[0]);
            uint16_t *pixels = (uint16_t *)(destination + row * stride);
            for (int column = 0; column < width; column++) pixels[column] = source[column] << 6;
        }
    }
    if (valid && packed) valid = copy_plane(output, 1, frame->data[1], frame->linesize[1], chromaWidth * 2 * elementBytes, chromaHeight);
    if (valid && !packed) {
        valid = frame->data[1] && frame->data[2] && frame->linesize[1] >= chromaWidth * elementBytes && frame->linesize[2] >= chromaWidth * elementBytes;
        valid = valid && CVPixelBufferGetBytesPerRowOfPlane(output, 1) >= (size_t)chromaWidth * 2 * elementBytes && CVPixelBufferGetHeightOfPlane(output, 1) >= (size_t)chromaHeight;
        if (valid) {
            uint8_t *destination = CVPixelBufferGetBaseAddressOfPlane(output, 1);
            size_t stride = CVPixelBufferGetBytesPerRowOfPlane(output, 1);
            for (int row = 0; row < chromaHeight; row++) {
                const uint8_t *cb = frame->data[1] + (size_t)row * frame->linesize[1];
                const uint8_t *cr = frame->data[2] + (size_t)row * frame->linesize[2];
                uint8_t *pixels = destination + row * stride;
                for (int column = 0; column < chromaWidth; column++) {
                    if (tenBit) {
                        ((uint16_t *)pixels)[column * 2] = ((const uint16_t *)cb)[column] << 6;
                        ((uint16_t *)pixels)[column * 2 + 1] = ((const uint16_t *)cr)[column] << 6;
                    } else {
                        pixels[column * 2] = cb[column];
                        pixels[column * 2 + 1] = cr[column];
                    }
                }
            }
        }
    }
    if (valid && alpha) valid = copy_plane(output, 2, frame->data[3], frame->linesize[3], width, height);
    CVPixelBufferUnlockBaseAddress(output, 0);
    if (!valid) {
        CVPixelBufferRelease(output);
        return NULL;
    }
    if (decoder->thumbnailInput) {
        attach_thumbnail_color(output, frame);
        if (decoder->codec->codec_id == AV_CODEC_ID_MPEG4) CVBufferSetAttachment(output, CFSTR("org.telegram.MediaDecode.thumbnailChroma422"), kCFBooleanTrue, kCVAttachmentMode_ShouldPropagate);
    } else attach_color(output, frame);
    return output;
}

static int convert_audio(MDDecoder *decoder, AVFrame *frame, MDDecodedFrame *output) {
    if (frame->sample_rate < 8000 || frame->sample_rate > 192000 || frame->nb_samples < 1 || frame->nb_samples > 65536 || frame->ch_layout.nb_channels < 1 || frame->ch_layout.nb_channels > 64) return -1;
    int channels = decoder->info.channels;
    if (!decoder->resampler || decoder->resamplerRate != frame->sample_rate || decoder->resamplerFormat != frame->format || av_channel_layout_compare(&decoder->resamplerLayout, &frame->ch_layout) != 0) {
        swr_free(&decoder->resampler);
        av_channel_layout_uninit(&decoder->resamplerLayout);
        AVChannelLayout destination;
        av_channel_layout_default(&destination, channels);
        int result = swr_alloc_set_opts2(&decoder->resampler, &destination, AV_SAMPLE_FMT_S16, decoder->info.sampleRate, &frame->ch_layout, (enum AVSampleFormat)frame->format, frame->sample_rate, 0, NULL);
        av_channel_layout_uninit(&destination);
        if (result < 0 || swr_init(decoder->resampler) < 0 || av_channel_layout_copy(&decoder->resamplerLayout, &frame->ch_layout) < 0) return -1;
        decoder->resamplerRate = frame->sample_rate;
        decoder->resamplerFormat = frame->format;
    }
    int capacity = swr_get_out_samples(decoder->resampler, frame->nb_samples);
    if (capacity < 1 || capacity > 131072) return -1;
    int bytes = capacity * channels * 2;
    if (bytes > decoder->audioCapacity) {
        uint8_t *audio = av_realloc(decoder->audio, bytes);
        if (!audio) return -1;
        decoder->audio = audio;
        decoder->audioCapacity = bytes;
    }
    int count = swr_convert(decoder->resampler, &decoder->audio, capacity, (const uint8_t **)frame->extended_data, frame->nb_samples);
    if (count <= 0) return count;
    output->audioBytes = decoder->audio;
    output->audioByteCount = count * channels * 2;
    output->sampleCount = count;
    output->sampleRate = decoder->info.sampleRate;
    output->channels = channels;
    return 1;
}

void MDDecodedFrameRelease(MDDecodedFrame *frame) {
    if (!frame) return;
    if (frame->pixelBuffer) CVPixelBufferRelease(frame->pixelBuffer);
    if (frame->releaseOutput) frame->releaseOutput(frame->budgetContext, frame->budgetSurface);
    memset(frame, 0, sizeof(*frame));
}

static int read_thumbnail_packet(MDDecoder *decoder) {
    int result;
    int skipped = 0;
    do {
        av_packet_unref(decoder->packet);
        result = av_read_frame(decoder->format, decoder->packet);
    } while (result >= 0 && decoder->packet->stream_index != decoder->stream && ++skipped < 16384);
    if (result < 0 || !(decoder->packet->flags & AV_PKT_FLAG_DISCARD)) return result;
    AVPacket *preroll = av_packet_clone(decoder->packet);
    if (!preroll) return AVERROR(ENOMEM);
    if (av_seek_frame(decoder->format, decoder->stream, 0, 0) >= 0) {
        for (int attempt = 0; attempt < 64; attempt++) {
            av_packet_unref(decoder->packet);
            result = av_read_frame(decoder->format, decoder->packet);
            if (result < 0) break;
            if (decoder->packet->stream_index == decoder->stream && (decoder->packet->flags & (AV_PKT_FLAG_KEY | AV_PKT_FLAG_DISCARD)) == AV_PKT_FLAG_KEY) {
                av_packet_free(&preroll);
                return result;
            }
        }
    }
    av_packet_unref(decoder->packet);
    av_packet_move_ref(decoder->packet, preroll);
    av_packet_free(&preroll);
    decoder->packet->flags &= ~AV_PKT_FLAG_DISCARD;
    return 0;
}

int32_t MDDecoderRead(MDDecoder *decoder, MDDecodedFrame *output) {
    if (!decoder || !output || decoder->failed) return -1;
    memset(output, 0, sizeof(*output));
    AVStream *stream = decoder->format->streams[decoder->stream];
    for (int attempt = 0; attempt < 16384; attempt++) {
        enter_execution(decoder);
        int result = decoder->pendingFrame ? 0 : (decoder->professionalSession ? professional_receive(decoder) : avcodec_receive_frame(decoder->codec, decoder->frame));
#if defined(MEDIA_DECODE_LAB_FAULTS)
        if (result == 0 && decoder->labFaultCountdown > 0 && --decoder->labFaultCountdown == 0) {
            if (decoder->labHang) { for (;;) pause(); }
            *(volatile uint8_t *)(uintptr_t)1 = 0;
        }
#endif
        leave_execution(decoder);
        if (result == 0) {
            if (decoder->video) {
                if (!valid_dimensions(decoder->frame->width, decoder->frame->height)) break;
                decoder->info.width = decoder->frame->width;
                decoder->info.height = decoder->frame->height;
                if (decoder->workingHardware && decoder->frame->format != AV_PIX_FMT_VIDEOTOOLBOX) {
                    if (!reserve_working(decoder, decoder->softwareWorkingBytes, decoder->outputHeadroomBytes)) {
                        decoder->pendingFrame = true;
                        memset(output, 0, sizeof(*output));
                        return MDDecodeBackpressure;
                    }
                    decoder->workingHardware = false;
                }
            }
            int64_t timestamp = decoder->video ? decoder->frame->best_effort_timestamp : decoder->frame->pts;
            if (timestamp == AV_NOPTS_VALUE) timestamp = decoder->video ? decoder->frame->pts : decoder->frame->best_effort_timestamp;
            if (!decoder->video && timestamp == AV_NOPTS_VALUE) timestamp = decoder->nextAudioTimestamp;
            int64_t duration = decoder->frame->duration;
            if (duration <= 0 && decoder->video) {
                AVRational rate = av_guess_frame_rate(decoder->format, stream, decoder->frame);
                if (rate.num > 0 && rate.den > 0) duration = av_rescale_q(1, av_inv_q(rate), stream->time_base);
            }
            if (duration <= 0 && !decoder->video && decoder->frame->sample_rate > 0) duration = av_rescale_q(decoder->frame->nb_samples, (AVRational){1, decoder->frame->sample_rate}, stream->time_base);
            if (!decoder->video) {
                if (timestamp == AV_NOPTS_VALUE || duration < 0 || __builtin_add_overflow(timestamp, duration, &decoder->nextAudioTimestamp)) decoder->nextAudioTimestamp = AV_NOPTS_VALUE;
            }
            bool timing = timestamp != AV_NOPTS_VALUE && duration >= 0 && !__builtin_mul_overflow(timestamp, stream->time_base.num, &output->pts) && !__builtin_mul_overflow(duration, stream->time_base.num, &output->duration);
            output->timescale = stream->time_base.den;
            bool converted = false;
            if (timing) {
                if (decoder->video) {
                    decoder->outputBackpressure = false;
                    output->hardwareAccelerated = decoder->frame->format == AV_PIX_FMT_VIDEOTOOLBOX;
                    output->pixelBuffer = convert_video(decoder, decoder->frame);
                    converted = output->pixelBuffer != NULL;
                    if (converted && decoder->reserveOutput) {
                        IOSurfaceRef surface = CVPixelBufferGetIOSurface(output->pixelBuffer);
                        uint32_t identifier = surface ? IOSurfaceGetID(surface) : 0;
                        if (identifier && decoder->reserveOutput(decoder->budgetContext, identifier, IOSurfaceGetAllocSize(surface))) {
                            output->budgetContext = decoder->budgetContext;
                            output->budgetSurface = identifier;
                            output->releaseOutput = decoder->releaseOutput;
                        } else {
                            MDDecodedFrameRelease(output);
                            decoder->outputBackpressure = true;
                            converted = false;
                        }
                    }
                    output->colorMatrix = decoder->frame->colorspace == AVCOL_SPC_BT709 ? 2 : 1;
                    if (decoder->frame->colorspace == AVCOL_SPC_BT2020_NCL || decoder->frame->colorspace == AVCOL_SPC_BT2020_CL) output->colorMatrix = 3;
                    output->colorPrimaries = decoder->frame->color_primaries == AVCOL_PRI_BT2020 ? 3 : (decoder->frame->color_primaries == AVCOL_PRI_SMPTE170M ? 2 : 1);
                    output->transferFunction = decoder->frame->color_trc == AVCOL_TRC_SMPTE2084 ? 3 : (decoder->frame->color_trc == AVCOL_TRC_ARIB_STD_B67 ? 4 : (decoder->frame->color_trc == AVCOL_TRC_IEC61966_2_1 ? 2 : 1));
                    const AVFrame *frame = decoder->frame;
                    const AVCodecParameters *parameters = stream->codecpar;
                    if (converted && !decoder->thumbnailInput && parameters->codec_id == AV_CODEC_ID_H264 &&
                        frame->colorspace == AVCOL_SPC_UNSPECIFIED && parameters->color_space == AVCOL_SPC_UNSPECIFIED &&
                        frame->color_primaries == AVCOL_PRI_UNSPECIFIED && parameters->color_primaries == AVCOL_PRI_UNSPECIFIED &&
                        frame->color_trc == AVCOL_TRC_UNSPECIFIED && parameters->color_trc == AVCOL_TRC_UNSPECIFIED &&
                        CVPixelBufferGetPixelFormatType(output->pixelBuffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
                        const bool hd = frame->width > 704 || frame->height > 576;
                        output->colorMatrix = hd ? 2 : 1;
                        output->colorPrimaries = hd ? 1 : 2;
                    }
                    if (decoder->professionalSession) {
                        output->colorMatrix = professional_matrix(parameters);
                        output->colorPrimaries = professional_primaries(parameters);
                    }
                    output->fullRange = decoder->frame->color_range == AVCOL_RANGE_JPEG || decoder->frame->format == AV_PIX_FMT_YUVJ420P || decoder->frame->format == AV_PIX_FMT_YUVJ422P || decoder->frame->format == AV_PIX_FMT_YUVJ444P;
                } else {
                    int audioStatus = convert_audio(decoder, decoder->frame, output);
                    if (audioStatus == 0) {
                        av_frame_unref(decoder->frame);
                        continue;
                    }
                    converted = audioStatus > 0;
                }
            }
            if (decoder->outputBackpressure) {
                decoder->pendingFrame = true;
                memset(output, 0, sizeof(*output));
                return MDDecodeBackpressure;
            }
            decoder->pendingFrame = false;
            av_frame_unref(decoder->frame);
            if (converted) return MDDecodeFrame;
            break;
        }
        if (result == AVERROR_EOF) return 0;
        if (result != AVERROR(EAGAIN) || decoder->draining) break;
        do {
            av_packet_unref(decoder->packet);
            result = decoder->thumbnailInput ? (decoder->thumbnailPacketSent ? AVERROR_EOF : read_thumbnail_packet(decoder)) : av_read_frame(decoder->format, decoder->packet);
        } while (result >= 0 && decoder->packet->stream_index != decoder->stream && ++attempt < 16384);
        if (result == AVERROR_EOF) {
            decoder->draining = true;
            enter_execution(decoder);
            result = decoder->professionalSession ? professional_send(decoder, NULL) : avcodec_send_packet(decoder->codec, NULL);
            leave_execution(decoder);
            if (result < 0) break;
        } else {
            if (result < 0 || decoder->packet->stream_index != decoder->stream || decoder->packet->size > 67108864) break;
            enter_execution(decoder);
            result = decoder->professionalSession ? professional_send(decoder, decoder->packet) : avcodec_send_packet(decoder->codec, decoder->packet);
            decoder->thumbnailPacketSent = result >= 0 && !(decoder->packet->flags & AV_PKT_FLAG_DISCARD);
            leave_execution(decoder);
            if (result < 0) break;
        }
        av_packet_unref(decoder->packet);
    }
    MDDecodedFrameRelease(output);
    decoder->failed = true;
    return -1;
}

CVPixelBufferRef MDDecoderPrewarm(void) {
    static const uint8_t keyframe[] = {0x82, 0x49, 0x83, 0x42, 0x00, 0x00, 0xf0, 0x00, 0xf6, 0x00, 0x38, 0x24, 0x1c, 0x18, 0x4a, 0x00, 0x00, 0x30, 0x60, 0x00, 0x00, 0x10, 0xbf, 0xff, 0xfd, 0x48, 0x8c, 0x00};
    MDDecoder *decoder = calloc(1, sizeof(MDDecoder));
    if (!decoder) return NULL;
    decoder->fd = -1;
    const AVCodec *codec = avcodec_find_decoder_by_name("libvpx-vp9");
    decoder->codec = codec ? avcodec_alloc_context3(codec) : NULL;
    decoder->frame = av_frame_alloc();
    decoder->packet = av_packet_alloc();
    CVPixelBufferRef result = NULL;
    if (decoder->codec && decoder->frame && decoder->packet) {
        decoder->codec->thread_count = 1;
        if (avcodec_open2(decoder->codec, codec, NULL) == 0 && av_new_packet(decoder->packet, sizeof(keyframe)) == 0) {
            memcpy(decoder->packet->data, keyframe, sizeof(keyframe));
            if (avcodec_send_packet(decoder->codec, decoder->packet) == 0 && avcodec_receive_frame(decoder->codec, decoder->frame) == 0) {
                result = convert_video(decoder, decoder->frame);
            }
        }
    }
    MDDecoderClose(decoder);
    return result;
}

bool MDDecoderSeek(MDDecoder *decoder, int64_t value, int32_t timescale) {
    if (!decoder || value < 0 || timescale <= 0 || decoder->failed) return false;
    AVStream *stream = decoder->format->streams[decoder->stream];
    int64_t timestamp = av_rescale_q(value, (AVRational){1, timescale}, stream->time_base);
    if (timestamp < 0 || timestamp == INT64_MAX || av_seek_frame(decoder->format, decoder->stream, timestamp, AVSEEK_FLAG_BACKWARD) < 0) return false;
    enter_execution(decoder);
    avcodec_flush_buffers(decoder->codec);
    leave_execution(decoder);
    if (decoder->professionalImage) CVPixelBufferRelease(decoder->professionalImage);
    decoder->professionalImage = NULL;
    decoder->professionalDrained = false;
    av_packet_unref(decoder->packet);
    av_frame_unref(decoder->frame);
    av_frame_unref(decoder->softwareFrame);
    swr_free(&decoder->resampler);
    av_channel_layout_uninit(&decoder->resamplerLayout);
    decoder->resamplerFormat = AV_SAMPLE_FMT_NONE;
    decoder->nextAudioTimestamp = AV_NOPTS_VALUE;
    decoder->draining = false;
    decoder->pendingFrame = false;
    decoder->outputBackpressure = false;
    return true;
}
