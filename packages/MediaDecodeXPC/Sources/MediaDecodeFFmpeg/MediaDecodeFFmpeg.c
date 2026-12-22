#include "MediaDecodeFFmpeg.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOSurface/IOSurface.h>
#include <Accelerate/Accelerate.h>
#include <VideoToolbox/VideoToolbox.h>
#include <errno.h>
#include <limits.h>
#include <malloc/malloc.h>
#include <mach/mach.h>
#include <stdlib.h>
#include <string.h>
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/pixdesc.h>
#include "MediaDecodeTransport.h"

struct MDDecoder {
    MDSession *session;
    MDDecodedFrame *output;
    bool thumbnail;
    AVFrame *softwareFrame;
    AVFrame *downsampledFrame;
    bool outputBackpressure;
    CVPixelBufferPoolRef pool;
    CFDictionaryRef poolLimits;
    CFDictionaryRef poolReuseLimits;
    void *budgetContext;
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

int32_t MDInputSinkWrite(MDInputSink *sink, CFDataRef data, int64_t offset, int32_t count) {
    return MDInputSinkWriteBytes(sink, CFDataGetBytePtr(data), CFDataGetLength(data), offset, count);
}

static bool supports_videotoolbox(const AVCodec *codec) {
    for (int index = 0; codec; index++) {
        const AVCodecHWConfig *config = avcodec_get_hw_config(codec, index);
        if (!config) break;
        if (config->device_type == AV_HWDEVICE_TYPE_VIDEOTOOLBOX && config->pix_fmt == AV_PIX_FMT_VIDEOTOOLBOX && (config->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX)) return true;
    }
    return false;
}

static const AVCodec *hardware_av1_decoder(void) {
    if (__builtin_available(macOS 14.0, *)) {
        const AVCodec *native = avcodec_find_decoder_by_name("av1");
        if (VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) && supports_videotoolbox(native)) return native;
    }
    return NULL;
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

static void attach_hardware(AVCodecContext *context, const AVCodec *codec) {
    if (!supports_videotoolbox(codec)) return;
    int result = av_hwdevice_ctx_create(&context->hw_device_ctx, AV_HWDEVICE_TYPE_VIDEOTOOLBOX, NULL, NULL, 0);
    if (result >= 0) context->get_format = hardware_format;
    else av_buffer_unref(&context->hw_device_ctx);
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

static bool professional_decodes(const AVCodecParameters *parameters) {
    return professional_codec_type(parameters) != 0;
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

static bool open_professional(void *context, const AVCodecParameters *parameters) {
    MDDecoder *decoder = context;
    CMVideoCodecType type = professional_codec_type(parameters);
    if (!type || !MDValidDimensions(parameters->width, parameters->height)) return false;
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

static int professional_send(void *context, const AVPacket *packet) {
    MDDecoder *decoder = context;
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

static int professional_receive(void *context, const AVCodecParameters *parameters, AVFrame *frame) {
    MDDecoder *decoder = context;
    if (!decoder->professionalImage) return decoder->professionalDrained ? AVERROR_EOF : AVERROR(EAGAIN);
    CVPixelBufferRef image = decoder->professionalImage;
    decoder->professionalImage = NULL;
    av_frame_unref(frame);
    AVBufferRef *reference = av_buffer_create((uint8_t *)image, 1, release_professional_image, image, AV_BUFFER_FLAG_READONLY);
    if (!reference) {
        CVPixelBufferRelease(image);
        return AVERROR(ENOMEM);
    }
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

static CVPixelBufferRef pixel_buffer(MDDecoder *decoder, int width, int height, OSType format) {
    if (!MDValidDimensions(width, height)) return NULL;
    if (decoder->thumbnail) {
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

static AVFrame *planar_frame_for_420(MDDecoder *decoder, AVFrame *frame) {
    bool alpha = frame->format == AV_PIX_FMT_YUVA422P || frame->format == AV_PIX_FMT_YUVA444P;
    bool fullWidth = frame->format == AV_PIX_FMT_YUV444P || frame->format == AV_PIX_FMT_YUVJ444P || frame->format == AV_PIX_FMT_YUVA444P;
    if (!alpha && !fullWidth && frame->format != AV_PIX_FMT_YUV422P && frame->format != AV_PIX_FMT_YUVJ422P) return frame;
    if (!MDValidDimensions(frame->width, frame->height)) return NULL;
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
    if (!thumbnail_high_depth_format(frame->format) || !MDValidDimensions(frame->width, frame->height)) return false;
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

static CVPixelBufferRef convert_video(MDDecoder *decoder, AVFrame *frame, enum AVCodecID codec) {
    if (!MDValidDimensions(frame->width, frame->height)) return NULL;
    if (frame->format == AV_PIX_FMT_VIDEOTOOLBOX) {
        CVPixelBufferRef output = (CVPixelBufferRef)frame->data[3];
        if (output && CVPixelBufferGetIOSurface(output) && CVPixelBufferGetWidth(output) <= 8192 && CVPixelBufferGetHeight(output) <= 8192) {
            if (decoder->thumbnail) attach_thumbnail_color(output, frame);
            return CVPixelBufferRetain(output);
        }
        av_frame_unref(decoder->softwareFrame);
        if (av_hwframe_transfer_data(decoder->softwareFrame, frame, 0) < 0) return NULL;
        if (av_frame_copy_props(decoder->softwareFrame, frame) < 0) return NULL;
        frame = decoder->softwareFrame;
    }
    if (decoder->thumbnail && thumbnail_high_depth_format(frame->format)) {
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
    MDFrameLayout layout;
    if (!MDFrameGetLayout(frame, &layout)) return NULL;
    OSType format = layout.alpha ? kCVPixelFormatType_420YpCbCr8VideoRange_8A_TriPlanar : (layout.tenBit ? (layout.fullRange ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange) : (layout.fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange));
    CVPixelBufferRef output = pixel_buffer(decoder, frame->width, frame->height, format);
    if (!output) return NULL;
    if (CVPixelBufferLockBaseAddress(output, 0) != kCVReturnSuccess) {
        CVPixelBufferRelease(output);
        return NULL;
    }
    bool valid = CVPixelBufferGetPlaneCount(output) == (size_t)layout.planeCount;
    for (int plane = 0; valid && plane < layout.planeCount; plane++) {
        valid = MDFrameWritePlane(frame, plane, CVPixelBufferGetBaseAddressOfPlane(output, plane), CVPixelBufferGetBytesPerRowOfPlane(output, plane), CVPixelBufferGetHeightOfPlane(output, plane));
    }
    CVPixelBufferUnlockBaseAddress(output, 0);
    if (!valid) {
        CVPixelBufferRelease(output);
        return NULL;
    }
    if (decoder->thumbnail) {
        attach_thumbnail_color(output, frame);
        if (codec == AV_CODEC_ID_MPEG4) CVBufferSetAttachment(output, CFSTR("org.telegram.MediaDecode.thumbnailChroma422"), kCFBooleanTrue, kCVAttachmentMode_ShouldPropagate);
    } else attach_color(output, frame);
    return output;
}

void MDDecodedFrameRelease(MDDecodedFrame *frame) {
    if (!frame) return;
    if (frame->pixelBuffer) CVPixelBufferRelease(frame->pixelBuffer);
    if (frame->releaseOutput) frame->releaseOutput(frame->budgetContext, frame->budgetSurface);
    memset(frame, 0, sizeof(*frame));
}

void MDDecodedFrameSetPixelBuffer(MDDecodedFrame *frame, CVPixelBufferRef buffer) {
    CVPixelBufferRef previous = frame->pixelBuffer;
    frame->pixelBuffer = CVPixelBufferRetain(buffer);
    if (previous) CVPixelBufferRelease(previous);
}

bool MDDecodedFrameSetAudio(MDDecodedFrame *frame, CMBlockBufferRef block, CFMutableDataRef storage, size_t count) {
    CFIndex length = CFDataGetLength(storage);
    if (count == 0 || count > INT32_MAX || length < 0 || count > (size_t)length || CMBlockBufferGetDataLength(block) < count) return false;
    uint8_t *bytes = CFDataGetMutableBytePtr(storage);
    if (!bytes || CMBlockBufferCopyDataBytes(block, 0, count, bytes) != kCMBlockBufferNoErr) return false;
    frame->audioBytes = bytes;
    frame->audioByteCount = (int32_t)count;
    return true;
}

bool MDDecodedFrameHasAudio(const MDDecodedFrame *frame) {
    return frame->audioBytes != NULL;
}

CFDataRef MDDecodedFrameCopyAudio(const MDDecodedFrame *frame) {
    if (!frame->audioBytes || frame->audioByteCount <= 0) return NULL;
    uint8_t *bytes = malloc((size_t)frame->audioByteCount);
    if (!bytes) return NULL;
    memcpy(bytes, frame->audioBytes, (size_t)frame->audioByteCount);
    return MDDataCreateTakingBytes(bytes, (size_t)frame->audioByteCount);
}

size_t MDDecodedFrameWriteAudio(const MDDecodedFrame *frame, IOSurfaceRef ring, size_t capacity) {
    if (!frame->audioBytes || frame->audioByteCount <= 0) return 0;
    return MDRingWriteBytes(ring, capacity, frame->audioBytes, (size_t)frame->audioByteCount);
}

static MDSessionOutput output_video(void *context, const AVCodecParameters *parameters, AVFrame *frame, MDSessionFrame *output) {
    MDDecoder *decoder = context;
    MDDecodedFrame *decoded = decoder->output;
    decoder->outputBackpressure = false;
    decoded->pixelBuffer = convert_video(decoder, frame, parameters->codec_id);
    if (decoded->pixelBuffer && decoder->reserveOutput) {
        IOSurfaceRef surface = CVPixelBufferGetIOSurface(decoded->pixelBuffer);
        uint32_t identifier = surface ? IOSurfaceGetID(surface) : 0;
        if (identifier && decoder->reserveOutput(decoder->budgetContext, identifier, IOSurfaceGetAllocSize(surface))) {
            decoded->budgetContext = decoder->budgetContext;
            decoded->budgetSurface = identifier;
            decoded->releaseOutput = decoder->releaseOutput;
        } else {
            MDDecodedFrameRelease(decoded);
            decoder->outputBackpressure = true;
        }
    }
    if (!decoded->pixelBuffer) return decoder->outputBackpressure ? MDSessionOutputBusy : MDSessionOutputFailed;
    output->videoRange420 = CVPixelBufferGetPixelFormatType(decoded->pixelBuffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    if (decoder->professionalSession) {
        output->colorMatrix = professional_matrix(parameters);
        output->colorPrimaries = professional_primaries(parameters);
    }
    return MDSessionOutputReady;
}

static const MDSessionPlatform platform = {
    .hardwareAV1Decoder = hardware_av1_decoder,
    .attachHardware = attach_hardware,
    .decodes = professional_decodes,
    .open = open_professional,
    .send = professional_send,
    .receive = professional_receive,
    .output = output_video,
};

static MDDecoder *create_decoder(bool thumbnail) {
    MDDecoder *decoder = calloc(1, sizeof(*decoder));
    if (!decoder) return NULL;
    decoder->thumbnail = thumbnail;
    decoder->softwareFrame = av_frame_alloc();
    if (decoder->softwareFrame) return decoder;
    MDDecoderClose(decoder);
    return NULL;
}

static MDDecoder *attach_session(MDDecoder *decoder, MDSession *session) {
    decoder->session = session;
    if (session) return decoder;
    MDDecoderClose(decoder);
    return NULL;
}

MDDecoder *MDDecoderOpen(int fd, bool video, bool hardware) {
    return MDDecoderOpenWithOptions(fd, video, hardware, false);
}

MDDecoder *MDDecoderOpenWithOptions(int fd, bool video, bool hardware, bool ignoreEditList) {
    MDDecoder *decoder = create_decoder(false);
    if (!decoder) return NULL;
    MDSessionOptions options = {video, hardware, ignoreEditList, NULL, NULL, &platform, decoder};
    return attach_session(decoder, MDSessionOpenFile(fd, &options));
}

MDDecoder *MDDecoderOpenInput(void *context, int64_t size, MDInputRead read, bool video, bool hardware) {
    return MDDecoderOpenInputWithOptions(context, size, read, video, hardware, false);
}

MDDecoder *MDDecoderOpenInputWithOptions(void *context, int64_t size, MDInputRead read, bool video, bool hardware, bool ignoreEditList) {
    MDDecoder *decoder = create_decoder(false);
    if (!decoder) return NULL;
    MDSessionOptions options = {video, hardware, ignoreEditList, NULL, NULL, &platform, decoder};
    return attach_session(decoder, MDSessionOpenInput(context, size, read, &options));
}

MDDecoder *MDDecoderOpenThumbnailInputWithBudget(void *context, int64_t size, MDInputRead read, MDThumbnailReserve reserve) {
    MDDecoder *decoder = create_decoder(true);
    if (!decoder) return NULL;
    MDSessionOptions options = {true, false, false, NULL, NULL, &platform, decoder};
    return attach_session(decoder, MDSessionOpenThumbnailInput(context, size, read, reserve, &options));
}

MDDecoder *MDDecoderOpenWithBudget(int fd, bool video, bool hardware, bool ignoreEditList, void *context, MDWorkingReserve reserve) {
    MDDecoder *decoder = create_decoder(false);
    if (!decoder) return NULL;
    MDSessionOptions options = {video, hardware, ignoreEditList, context, reserve, &platform, decoder};
    return attach_session(decoder, MDSessionOpenFile(context && reserve ? fd : -1, &options));
}

MDDecoder *MDDecoderOpenInputWithBudget(void *input, int64_t size, MDInputRead read, bool video, bool hardware, bool ignoreEditList, void *context, MDWorkingReserve reserve) {
    MDDecoder *decoder = create_decoder(false);
    if (!decoder) return NULL;
    MDSessionOptions options = {video, hardware, ignoreEditList, context, reserve, &platform, decoder};
    return attach_session(decoder, MDSessionOpenInput(context && reserve ? input : NULL, size, read, &options));
}

MDMediaInfo MDDecoderGetInfo(const MDDecoder *decoder) {
    return MDSessionGetInfo(decoder ? decoder->session : NULL);
}

int32_t MDDecoderRead(MDDecoder *decoder, MDDecodedFrame *output) {
    if (!decoder || !output) return MDDecodeError;
    memset(output, 0, sizeof(*output));
    MDSessionFrame frame;
    decoder->output = output;
    int32_t status = MDSessionRead(decoder->session, &frame);
    decoder->output = NULL;
    if (status != MDDecodeFrame) return status;
    output->audioBytes = frame.audioBytes;
    output->audioByteCount = frame.audioByteCount;
    output->sampleCount = frame.sampleCount;
    output->sampleRate = frame.sampleRate;
    output->channels = frame.channels;
    output->pts = frame.pts;
    output->duration = frame.duration;
    output->timescale = frame.timescale;
    output->colorMatrix = frame.colorMatrix;
    output->colorPrimaries = frame.colorPrimaries;
    output->transferFunction = frame.transferFunction;
    output->fullRange = frame.fullRange;
    output->hardwareAccelerated = frame.hardwareAccelerated;
    return status;
}

bool MDDecoderSeek(MDDecoder *decoder, int64_t value, int32_t timescale) {
    if (!decoder || !MDSessionSeek(decoder->session, value, timescale)) return false;
    if (decoder->professionalImage) CVPixelBufferRelease(decoder->professionalImage);
    decoder->professionalImage = NULL;
    decoder->professionalDrained = false;
    av_frame_unref(decoder->softwareFrame);
    return true;
}

void MDDecoderClose(MDDecoder *decoder) {
    if (!decoder) return;
    releaseOutputPool(decoder);
    if (decoder->poolLimits) CFRelease(decoder->poolLimits);
    av_frame_free(&decoder->softwareFrame);
    av_frame_free(&decoder->downsampledFrame);
    close_professional(decoder);
    MDSessionClose(decoder->session);
    free(decoder);
}

CVPixelBufferRef MDDecoderPrewarm(void) {
    static const uint8_t keyframe[] = {0x82, 0x49, 0x83, 0x42, 0x00, 0x00, 0xf0, 0x00, 0xf6, 0x00, 0x38, 0x24, 0x1c, 0x18, 0x4a, 0x00, 0x00, 0x30, 0x60, 0x00, 0x00, 0x10, 0xbf, 0xff, 0xfd, 0x48, 0x8c, 0x00};
    MDDecoder *decoder = create_decoder(false);
    if (!decoder) return NULL;
    const AVCodec *codec = avcodec_find_decoder_by_name("libvpx-vp9");
    AVCodecContext *context = codec ? avcodec_alloc_context3(codec) : NULL;
    AVFrame *frame = av_frame_alloc();
    AVPacket *packet = av_packet_alloc();
    CVPixelBufferRef result = NULL;
    if (context && frame && packet) {
        context->thread_count = 1;
        if (avcodec_open2(context, codec, NULL) == 0 && av_new_packet(packet, sizeof(keyframe)) == 0) {
            memcpy(packet->data, keyframe, sizeof(keyframe));
            if (avcodec_send_packet(context, packet) == 0 && avcodec_receive_frame(context, frame) == 0) {
                result = convert_video(decoder, frame, codec->id);
            }
        }
    }
    av_frame_free(&frame);
    av_packet_free(&packet);
    avcodec_free_context(&context);
    MDDecoderClose(decoder);
    return result;
}
