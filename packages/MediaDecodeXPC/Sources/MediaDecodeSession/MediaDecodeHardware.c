#include "MediaDecodeHardware.h"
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

const AVCodec *MDHardwareDecoder(const AVCodecParameters *parameters) {
    if ((int64_t)parameters->width * parameters->height < smallest_picture) return NULL;
    const AVCodec *codec = parameters->codec_id == AV_CODEC_ID_AV1 ? avcodec_find_decoder_by_name("av1") : avcodec_find_decoder(parameters->codec_id);
    return supports_card(codec) ? codec : NULL;
}

void MDHardwareAttach(AVCodecContext *context, const AVCodec *codec) {
    if (!supports_card(codec) || !(context->hw_device_ctx = shared_device())) return;
    context->get_format = card_format;
}
#else
const AVCodec *MDHardwareDecoder(const AVCodecParameters *parameters) { return NULL; }
void MDHardwareAttach(AVCodecContext *context, const AVCodec *codec) {}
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
