#include "MediaDecodeHardware.h"
#include "MediaDecodeSession.h"
#include <libavutil/hwcontext.h>
#include <libavutil/pixdesc.h>
#if defined(_WIN32)
#define COBJMACROS
#include <windows.h>
#include <libavutil/hwcontext_d3d11va.h>

static const int64_t smallest_picture = 1280 * 720;
static const ULONGLONG milliseconds_between_tries = 60000;

static AVBufferRef *shared_device(void) {
    static SRWLOCK lock = SRWLOCK_INIT;
    static AVBufferRef *device = NULL;
    static ULONGLONG next_try = 0;
    AcquireSRWLockExclusive(&lock);
    if (device) {
        AVD3D11VADeviceContext *direct = ((AVHWDeviceContext *)device->data)->hwctx;
        if (ID3D11Device_GetDeviceRemovedReason(direct->device) != S_OK) av_buffer_unref(&device);
    }
    if (!device && GetTickCount64() >= next_try && av_hwdevice_ctx_create(&device, AV_HWDEVICE_TYPE_D3D11VA, NULL, NULL, 0) < 0) {
        device = NULL;
        next_try = GetTickCount64() + milliseconds_between_tries;
    }
    AVBufferRef *shared = device ? av_buffer_ref(device) : NULL;
    ReleaseSRWLockExclusive(&lock);
    return shared;
}

bool MDHardwareSharesMemory(void) {
    AVBufferRef *device = shared_device();
    if (!device) return false;
    D3D11_FEATURE_DATA_D3D11_OPTIONS2 options = { 0 };
    AVD3D11VADeviceContext *direct = ((AVHWDeviceContext *)device->data)->hwctx;
    bool shares = ID3D11Device_CheckFeatureSupport(direct->device, D3D11_FEATURE_D3D11_OPTIONS2, &options, sizeof(options)) == S_OK && options.UnifiedMemoryArchitecture;
    av_buffer_unref(&device);
    return shares;
}

static bool supports_card(const AVCodec *codec) {
    const AVCodecHWConfig *config;
    for (int index = 0; codec && (config = avcodec_get_hw_config(codec, index)); index++) {
        if (config->device_type == AV_HWDEVICE_TYPE_D3D11VA && (config->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX)) return true;
    }
    return false;
}

static enum AVPixelFormat card_format(AVCodecContext *context, const enum AVPixelFormat *formats) {
    enum AVPixelFormat other = AV_PIX_FMT_NONE;
    for (const enum AVPixelFormat *format = formats; *format != AV_PIX_FMT_NONE; format++) {
        if (*format == AV_PIX_FMT_D3D11) return *format;
        const AVPixFmtDescriptor *description = av_pix_fmt_desc_get(*format);
        if (other == AV_PIX_FMT_NONE && description && !(description->flags & AV_PIX_FMT_FLAG_HWACCEL)) other = *format;
    }
    return other;
}

static int pictures_kept(const AVCodecContext *context) {
    if (context->codec_id == AV_CODEC_ID_H264) return context->refs + context->has_b_frames;
    if (context->codec_id != AV_CODEC_ID_HEVC) return 16;
    int64_t pixels = (int64_t)context->coded_width * context->coded_height, largest = context->level > 156 ? 35651584 : (context->level > 123 ? 8912896 : 2228224);
    return pixels <= largest / 4 ? 16 : (pixels <= largest / 2 ? 12 : (pixels <= largest * 3 / 4 ? 8 : 6));
}

static enum AVPixelFormat small_pool_format(AVCodecContext *context, const enum AVPixelFormat *formats) {
    enum AVPixelFormat format = card_format(context, formats);
    AVBufferRef *pool = NULL;
    if (format != AV_PIX_FMT_D3D11 || avcodec_get_hw_frames_parameters(context, context->hw_device_ctx, format, &pool) < 0) return format;
    AVHWFramesContext *frames = (AVHWFramesContext *)pool->data;
    frames->initial_pool_size = FFMIN(frames->initial_pool_size, pictures_kept(context)) + 3;
    if (av_hwframe_ctx_init(pool) >= 0) context->hw_frames_ctx = pool;
    else av_buffer_unref(&pool);
    return format;
}

void MDHardwareFlush(void) {
    AVBufferRef *device = shared_device();
    if (!device) return;
    AVD3D11VADeviceContext *direct = ((AVHWDeviceContext *)device->data)->hwctx;
    direct->lock(direct->lock_ctx);
    ID3D11DeviceContext_Flush(direct->device_context);
    direct->unlock(direct->lock_ctx);
    av_buffer_unref(&device);
}

const AVCodec *MDHardwareDecoder(const AVCodecParameters *parameters) {
    if ((int64_t)parameters->width * parameters->height < smallest_picture) return NULL;
    const AVCodec *codec = parameters->codec_id == AV_CODEC_ID_AV1 ? avcodec_find_decoder_by_name("av1") : avcodec_find_decoder(parameters->codec_id);
    return supports_card(codec) ? codec : NULL;
}

void MDHardwareAttach(AVCodecContext *context, const AVCodec *codec, bool smallPool) {
    if (!supports_card(codec) || !(context->hw_device_ctx = shared_device())) return;
    context->get_format = smallPool ? small_pool_format : card_format;
}
#else
bool MDHardwareSharesMemory(void) { return false; }
void MDHardwareFlush(void) {}
const AVCodec *MDHardwareDecoder(const AVCodecParameters *parameters) { return NULL; }
void MDHardwareAttach(AVCodecContext *context, const AVCodec *codec, bool smallPool) {}
#endif

bool MDHardwareCopyBack(AVFrame *frame) {
    AVFrame *copy = av_frame_alloc();
    bool copied = copy && av_hwframe_transfer_data(copy, frame, 0) >= 0 && av_frame_copy_props(copy, frame) >= 0;
    if (copied) {
        av_frame_unref(frame);
        av_frame_move_ref(frame, copy);
    }
    av_frame_free(&copy);
    return copied;
}
