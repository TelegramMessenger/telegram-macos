#include "ImageDecodeHEIFNative.h"

#include <libavcodec/avcodec.h>
#include <libavcodec/bsf.h>
#include <libavutil/common.h>
#include <libavutil/log.h>
#include <libavutil/mem.h>
#include <libavutil/pixdesc.h>
#include <limits.h>
#include <string.h>

struct ImageDecodeHEIFDecoder {
    AVCodecContext *context;
    AVPacket *packet;
    AVFrame *frame;
    int32_t maximumWidth, maximumHeight;
    int buffers;
};

extern const AVCodec ff_hevc_decoder, ff_libdav1d_decoder;

static const AVCodec *const codecs[] = {&ff_hevc_decoder, &ff_libdav1d_decoder};
static const size_t codecCount = sizeof(codecs) / sizeof(*codecs);

const AVCodec *av_codec_iterate(void **opaque) {
    const uintptr_t next = (uintptr_t)*opaque;
    if (next >= codecCount) {
        return NULL;
    }
    *opaque = (void *)(next + 1);
    return codecs[next];
}

const AVCodec *avcodec_find_decoder(enum AVCodecID identifier) {
    for (size_t index = 0; index < codecCount; index++) {
        if (codecs[index]->id == identifier) {
            return codecs[index];
        }
    }
    return NULL;
}

const AVCodec *avcodec_find_encoder(enum AVCodecID identifier) {
    return NULL;
}

const AVBitStreamFilter *av_bsf_iterate(void **opaque) {
    return NULL;
}

const AVBitStreamFilter *av_bsf_get_by_name(const char *name) {
    return NULL;
}

const AVClass *ff_bsf_child_class_iterate(void **opaque) {
    return NULL;
}

static int allocate(AVCodecContext *context, AVFrame *frame, int flags) {
    ImageDecodeHEIFDecoder *decoder = context->opaque;
    if (frame->width > decoder->maximumWidth || frame->height > decoder->maximumHeight || decoder->buffers > 0) {
        return AVERROR(EINVAL);
    }
    decoder->buffers++;
    return avcodec_default_get_buffer2(context, frame, flags);
}

void image_decode_heif_close(ImageDecodeHEIFDecoder *decoder) {
    if (!decoder) {
        return;
    }
    av_frame_free(&decoder->frame);
    av_packet_free(&decoder->packet);
    avcodec_free_context(&decoder->context);
    av_free(decoder);
}

ImageDecodeHEIFDecoder *image_decode_heif_open(bool av1, const uint8_t *configuration, size_t configurationSize, int32_t maximumWidth, int32_t maximumHeight) {
    av_log_set_level(AV_LOG_QUIET);
    const AVCodec *codec = av1 ? &ff_libdav1d_decoder : &ff_hevc_decoder;
    if (configurationSize == 0 || configurationSize > 1 << 16) {
        return NULL;
    }
    ImageDecodeHEIFDecoder *decoder = av_mallocz(sizeof(*decoder));
    if (!decoder) {
        return NULL;
    }
    decoder->context = avcodec_alloc_context3(codec);
    decoder->packet = av_packet_alloc();
    decoder->frame = av_frame_alloc();
    decoder->maximumWidth = maximumWidth;
    decoder->maximumHeight = maximumHeight;
    if (decoder->context && decoder->packet && decoder->frame) {
        decoder->context->extradata = av_mallocz(configurationSize + AV_INPUT_BUFFER_PADDING_SIZE);
        if (decoder->context->extradata) {
            memcpy(decoder->context->extradata, configuration, configurationSize);
            decoder->context->extradata_size = (int)configurationSize;
            decoder->context->thread_count = 1;
            decoder->context->opaque = decoder;
            decoder->context->get_buffer2 = allocate;
            decoder->context->max_pixels = (int64_t)maximumWidth * maximumHeight;
            decoder->context->err_recognition = AV_EF_CRCCHECK | AV_EF_BITSTREAM | AV_EF_BUFFER | AV_EF_EXPLODE;
            if (avcodec_open2(decoder->context, codec, NULL) >= 0
                && (av1 || (decoder->context->coded_width <= maximumWidth && decoder->context->coded_height <= maximumHeight))) {
                return decoder;
            }
        }
    }
    image_decode_heif_close(decoder);
    return NULL;
}

static bool describe(const AVFrame *frame, ImageDecodeHEIFPicture *picture) {
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(frame->format);
    const uint64_t refused = AV_PIX_FMT_FLAG_BE | AV_PIX_FMT_FLAG_PAL | AV_PIX_FMT_FLAG_BITSTREAM | AV_PIX_FMT_FLAG_HWACCEL | AV_PIX_FMT_FLAG_FLOAT;
    if (!format || (format->flags & refused) || frame->width <= 0 || frame->height <= 0 || format->comp[0].depth < 8 || format->comp[0].depth > 12) {
        return false;
    }
    const bool gray = format->nb_components < 3;
    if (!gray && !(format->flags & AV_PIX_FMT_FLAG_PLANAR)) {
        return false;
    }
    picture->width = frame->width;
    picture->height = frame->height;
    picture->chromaWidth = gray ? 0 : AV_CEIL_RSHIFT(frame->width, format->log2_chroma_w);
    picture->chromaHeight = gray ? 0 : AV_CEIL_RSHIFT(frame->height, format->log2_chroma_h);
    const bool direct = (format->flags & AV_PIX_FMT_FLAG_RGB) != 0;
    picture->matrix = direct ? AVCOL_SPC_RGB : frame->colorspace;
    picture->fullRange = direct || frame->color_range == AVCOL_RANGE_JPEG;
    return true;
}

bool image_decode_heif_decode(ImageDecodeHEIFDecoder *decoder, const uint8_t *data, size_t size, ImageDecodeHEIFPicture *picture) {
    if (!size || size > INT_MAX - AV_INPUT_BUFFER_PADDING_SIZE) {
        return false;
    }
    av_frame_unref(decoder->frame);
    decoder->buffers = 0;
    avcodec_flush_buffers(decoder->context);
    if (av_new_packet(decoder->packet, (int)size) < 0) {
        return false;
    }
    memcpy(decoder->packet->data, data, size);
    const int sent = avcodec_send_packet(decoder->context, decoder->packet);
    av_packet_unref(decoder->packet);
    if (sent < 0 || avcodec_send_packet(decoder->context, NULL) < 0 || avcodec_receive_frame(decoder->context, decoder->frame) < 0) {
        return false;
    }
    return describe(decoder->frame, picture);
}

static bool copyPlane(const AVFrame *frame, int plane, int width, int height, int depth, uint8_t *destination, size_t size) {
    if (size != (size_t)width * (size_t)height || !frame->data[plane]) {
        return false;
    }
    for (int y = 0; y < height; y++) {
        const uint8_t *line = frame->data[plane] + (ptrdiff_t)y * frame->linesize[plane];
        uint8_t *output = destination + (size_t)y * (size_t)width;
        if (depth == 8) {
            memcpy(output, line, width);
            continue;
        }
        for (int x = 0; x < width; x++) {
            uint16_t value;
            memcpy(&value, line + 2 * x, 2);
            const int rounded = (value + (1 << (depth - 9))) >> (depth - 8);
            output[x] = rounded > 255 ? 255 : rounded;
        }
    }
    return true;
}

bool image_decode_heif_copy(const ImageDecodeHEIFDecoder *decoder, int32_t width, int32_t height, uint8_t *luma, size_t lumaSize, uint8_t *blue, size_t blueSize, uint8_t *red, size_t redSize) {
    ImageDecodeHEIFPicture picture;
    if (!describe(decoder->frame, &picture) || width <= 0 || height <= 0 || width > picture.width || height > picture.height) {
        return false;
    }
    const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(decoder->frame->format);
    const int depth = format->comp[0].depth;
    const int chromaWidth = AV_CEIL_RSHIFT(width, format->log2_chroma_w), chromaHeight = AV_CEIL_RSHIFT(height, format->log2_chroma_h);
    if (!copyPlane(decoder->frame, 0, width, height, depth, luma, lumaSize)) {
        return false;
    }
    if (!picture.chromaWidth) {
        return blueSize == 0 && redSize == 0;
    }
    return copyPlane(decoder->frame, 1, chromaWidth, chromaHeight, depth, blue, blueSize)
        && copyPlane(decoder->frame, 2, chromaWidth, chromaHeight, depth, red, redSize);
}
