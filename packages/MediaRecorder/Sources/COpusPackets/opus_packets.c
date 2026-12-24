#include "opus_packets.h"

#include <opus.h>
#include <stdlib.h>
#include <string.h>

static OpusEncoder *encoder_of(opus_packet_encoder *encoder) {
    return (OpusEncoder *)encoder;
}

static OpusDecoder *decoder_of(opus_packet_decoder *decoder) {
    return (OpusDecoder *)decoder;
}

const char *opus_packets_version(void) {
    return opus_get_version_string();
}

opus_packet_encoder *opus_packet_encoder_create(int32_t rate, int32_t bitrate) {
    OpusEncoder *encoder = malloc((size_t)opus_encoder_get_size(1));
    if (encoder == NULL) {
        return NULL;
    }
    if (opus_encoder_init(encoder, rate, 1, OPUS_APPLICATION_AUDIO) != OPUS_OK ||
        opus_encoder_ctl(encoder, OPUS_SET_BITRATE(bitrate)) != OPUS_OK ||
        opus_encoder_ctl(encoder, OPUS_SET_LSB_DEPTH(16)) != OPUS_OK) {
        free(encoder);
        return NULL;
    }
    return (opus_packet_encoder *)encoder;
}

opus_packet_encoder *opus_packet_encoder_copy(const opus_packet_encoder *encoder) {
    size_t size = (size_t)opus_encoder_get_size(1);
    void *copy = malloc(size);
    if (copy != NULL) {
        memcpy(copy, encoder, size);
    }
    return copy;
}

void opus_packet_encoder_free(opus_packet_encoder *encoder) {
    free(encoder);
}

int32_t opus_packet_encoder_lookahead(opus_packet_encoder *encoder) {
    opus_int32 lookahead = 0;
    return opus_encoder_ctl(encoder_of(encoder), OPUS_GET_LOOKAHEAD(&lookahead)) == OPUS_OK ? lookahead : -1;
}

int32_t opus_packet_encode(opus_packet_encoder *encoder, const int16_t *samples, int32_t count, uint8_t *packet, int32_t capacity) {
    return opus_encode(encoder_of(encoder), samples, count, packet, capacity);
}

opus_packet_decoder *opus_packet_decoder_create(int32_t rate) {
    OpusDecoder *decoder = malloc((size_t)opus_decoder_get_size(1));
    if (decoder != NULL && opus_decoder_init(decoder, rate, 1) != OPUS_OK) {
        free(decoder);
        return NULL;
    }
    return (opus_packet_decoder *)decoder;
}

void opus_packet_decoder_free(opus_packet_decoder *decoder) {
    free(decoder);
}

int32_t opus_packet_decode(opus_packet_decoder *decoder, const uint8_t *packet, int32_t size, int16_t *samples, int32_t capacity) {
    return opus_decode(decoder_of(decoder), packet, size, samples, capacity, 0);
}
