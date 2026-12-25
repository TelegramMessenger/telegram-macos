#include <atomic>
#include "codec_api.h"
#include "cpu.h"

static thread_local bool is_plain, is_jump;

bool playback_h264_is_jump() { return is_jump; }

static uint32_t processor_features(int32_t *count) {
    return is_plain ? 0 : WelsCPUFeatureDetect(count);
}

#define WelsCPUFeatureDetect processor_features
#define WelsInitDecoder init_with_unchecked_transforms
#include "decoder.cpp"
#undef WelsInitDecoder

namespace WelsDec {

static std::atomic<PIdctResAddPredFunc> fast_transform;
static std::atomic<PIdctFourResAddPredFunc> fast_transforms;

static bool fits_16_bits(const int16_t *coefficients, int count) {
    uint16_t sum = 0;
    for (int index = 0; index < count; index++) sum += (uint16_t)abs(coefficients[index]) >> 6;
    return sum * 64 + count * 63 < 32000;
}

static void checked_transform(uint8_t *pixels, int32_t stride, int16_t *coefficients) {
    (fits_16_bits(coefficients, 16) ? fast_transform.load(std::memory_order_relaxed) : IdctResAddPred_c)(pixels, stride, coefficients);
}

static void checked_transforms(uint8_t *pixels, int32_t stride, int16_t *coefficients, const int8_t *counts) {
    (fits_16_bits(coefficients, 64) ? fast_transforms.load(std::memory_order_relaxed) : IdctFourResAddPred_<IdctResAddPred_c>)(pixels, stride, coefficients, counts);
}

extern "C" int32_t WelsInitDecoder(PWelsDecoderContext context, SLogContext *log) {
    const int32_t result = init_with_unchecked_transforms(context, log);
    if (context->uiCpuFlag != 0) {
        fast_transform.store(context->pIdctResAddPredFunc, std::memory_order_relaxed);
        fast_transforms.store(context->pIdctFourResAddPredFunc, std::memory_order_relaxed);
        context->pIdctResAddPredFunc = checked_transform;
        context->pIdctFourResAddPredFunc = checked_transforms;
    }
    return result;
}

}

struct playback_h264_decoder {
    ISVCDecoder *decoder;
    bool is_plain;
};

struct playback_h264_picture {
    const uint8_t *planes[3];
    uint32_t strides[2];
    uint32_t width, height;
};

static int show(int state, uint8_t *const planes[3], const SBufferInfo &info, playback_h264_picture *picture) {
    const SSysMEMBuffer &buffer = info.UsrData.sSystemBuffer;
    if (state != dsErrorFree) return -1;
    if (info.iBufferStatus != 1 || !planes[0] || !planes[1] || !planes[2]) return 0;
    if (buffer.iWidth < 0 || buffer.iHeight < 0 || buffer.iStride[0] < buffer.iWidth || buffer.iStride[1] < (buffer.iWidth + 1) / 2) return -1;
    for (int plane = 0; plane < 3; plane++) picture->planes[plane] = planes[plane];
    for (int kind = 0; kind < 2; kind++) picture->strides[kind] = (uint32_t)buffer.iStride[kind];
    picture->width = (uint32_t)buffer.iWidth;
    picture->height = (uint32_t)buffer.iHeight;
    return 1;
}

extern "C" {

void playback_h264_close(playback_h264_decoder *client) {
    client->decoder->Uninitialize();
    WelsDestroyDecoder(client->decoder);
    delete client;
}

playback_h264_decoder *playback_h264_open(int plain) {
    ISVCDecoder *decoder = nullptr;
    if (WelsCreateDecoder(&decoder) != 0 || !decoder) return nullptr;
    playback_h264_decoder *client = new playback_h264_decoder{decoder, plain != 0};
    SDecodingParam parameters = {};
    int level = WELS_LOG_QUIET;
    is_plain = client->is_plain;
    if (decoder->SetOption(DECODER_OPTION_TRACE_LEVEL, &level) != 0 || decoder->Initialize(&parameters) != 0) {
        playback_h264_close(client);
        return nullptr;
    }
    return client;
}

int playback_h264_decode(playback_h264_decoder *client, const uint8_t *data, int32_t size, int jump, playback_h264_picture *picture) {
    uint8_t *planes[3] = {};
    SBufferInfo info = {};
    is_plain = client->is_plain;
    is_jump = jump != 0;
    return show(client->decoder->DecodeFrameNoDelay(data, size, planes, &info), planes, info, picture);
}

}
