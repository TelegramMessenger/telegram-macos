#ifndef OPUS_PACKETS_H
#define OPUS_PACKETS_H

#include <stdint.h>

typedef struct opus_packet_encoder opus_packet_encoder;
typedef struct opus_packet_decoder opus_packet_decoder;

const char *opus_packets_version(void);

opus_packet_encoder *opus_packet_encoder_create(int32_t rate, int32_t bitrate);
opus_packet_encoder *opus_packet_encoder_copy(const opus_packet_encoder *encoder);
void opus_packet_encoder_free(opus_packet_encoder *encoder);
int32_t opus_packet_encoder_lookahead(opus_packet_encoder *encoder);
int32_t opus_packet_encode(opus_packet_encoder *encoder, const int16_t *samples, int32_t count, uint8_t *packet, int32_t capacity);

opus_packet_decoder *opus_packet_decoder_create(int32_t rate);
void opus_packet_decoder_free(opus_packet_decoder *decoder);
int32_t opus_packet_decode(opus_packet_decoder *decoder, const uint8_t *packet, int32_t size, int16_t *samples, int32_t capacity);

#endif
