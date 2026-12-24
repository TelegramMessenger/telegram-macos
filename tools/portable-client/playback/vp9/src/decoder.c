#include <stdlib.h>
#include "vpx/vp8dx.h"
#include "vpx/vpx_decoder.h"

typedef struct {
    const uint8_t *planes[3];
    uint32_t strides[3];
    uint32_t width, height;
    uint8_t is_bt709, is_full_range;
} client_vp9_picture;

vpx_codec_ctx_t *client_vp9_open(void) {
    vpx_codec_ctx_t *decoder = calloc(1, sizeof(*decoder));
    if (decoder && vpx_codec_dec_init(decoder, vpx_codec_vp9_dx(), NULL, 0) != VPX_CODEC_OK) {
        free(decoder);
        return NULL;
    }
    return decoder;
}

void client_vp9_close(vpx_codec_ctx_t *decoder) {
    vpx_codec_destroy(decoder);
    free(decoder);
}

int client_vp9_decode(vpx_codec_ctx_t *decoder, const uint8_t *data, uint32_t size, client_vp9_picture *picture) {
    vpx_codec_iter_t position = NULL;
    const vpx_image_t *image;
    int corrupted = 0;
    if (vpx_codec_decode(decoder, data, size, NULL, 0) != VPX_CODEC_OK) return -1;
    if (!(image = vpx_codec_get_frame(decoder, &position))) return 0;
    if (vpx_codec_control(decoder, VP8D_GET_FRAME_CORRUPTED, &corrupted) != VPX_CODEC_OK || corrupted || image->fmt != VPX_IMG_FMT_I420) return -1;
    for (int plane = 0; plane < 3; plane++) {
        if (!image->planes[plane] || image->stride[plane] <= 0) return -1;
        picture->planes[plane] = image->planes[plane];
        picture->strides[plane] = (uint32_t)image->stride[plane];
    }
    picture->width = image->d_w;
    picture->height = image->d_h;
    picture->is_bt709 = image->cs == VPX_CS_BT_709;
    picture->is_full_range = image->range == VPX_CR_FULL_RANGE;
    return 1;
}

// The SIMD transforms work with 16-bit values and the C code with 32-bit values, so an overflow in a damaged file would give other pictures.
// The transforms are linear: the sum of the inputs limits the value in every step, and below this sum none needs more than 16 bits.
int client_vp9_fits(const int16_t *input, int count) {
    int sum = 0;
    for (int index = 0; index < count; index++) sum += abs(input[index]);
    return sum < 16384;
}
