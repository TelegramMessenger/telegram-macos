#include "zip-deflate.h"

#include <limits.h>
#include <stdlib.h>
#include <zlib.h>

struct telegram_zip_deflater {
    z_stream stream;
    uLong crc;
};

telegram_zip_deflater *telegram_zip_deflater_create(void) {
    telegram_zip_deflater *deflater = calloc(1, sizeof(*deflater));
    if (deflater && deflateInit2(&deflater->stream, Z_BEST_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
        free(deflater);
        return NULL;
    }
    return deflater;
}

void telegram_zip_deflater_free(telegram_zip_deflater *deflater) {
    if (deflater) {
        deflateEnd(&deflater->stream);
        free(deflater);
    }
}

telegram_zip_deflate_result telegram_zip_deflater_run(telegram_zip_deflater *deflater, const uint8_t *input, size_t input_size, size_t *consumed, uint8_t *output, size_t output_capacity, size_t *written, int finish) {
    if (!deflater || !input || !consumed || !output || !written || input_size > UINT_MAX || output_capacity > UINT_MAX || *consumed > input_size || *written >= output_capacity) {
        return telegram_zip_deflate_failed;
    }
    z_stream *stream = &deflater->stream;
    const uint8_t *next = input + *consumed;
    stream->next_in = (Bytef *)next;
    stream->avail_in = (uInt)(input_size - *consumed);
    stream->next_out = output + *written;
    stream->avail_out = (uInt)(output_capacity - *written);
    int status = deflate(stream, finish ? Z_FINISH : Z_NO_FLUSH);
    size_t used = input_size - *consumed - stream->avail_in;
    if (used > 0) {
        deflater->crc = crc32(deflater->crc, next, (uInt)used);
    }
    *consumed += used;
    *written = output_capacity - stream->avail_out;
    stream->next_in = NULL;
    stream->next_out = NULL;
    return status == Z_STREAM_END ? telegram_zip_deflate_finished : status == Z_OK ? telegram_zip_deflate_more : telegram_zip_deflate_failed;
}

uint32_t telegram_zip_deflater_crc(const telegram_zip_deflater *deflater) {
    return deflater ? (uint32_t)deflater->crc : 0;
}

int telegram_zip_deflater_is_text(const telegram_zip_deflater *deflater) {
    return deflater && deflater->stream.data_type == Z_TEXT;
}
