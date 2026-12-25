#include "zlib-shim.h"

#include <limits.h>
#include <string.h>

int telegram_zlib_deflate(const uint8_t *input, size_t input_size, uint8_t *output, size_t output_capacity, int window, int level, int strategy, size_t *written) {
    if ((input_size && !input) || (output_capacity && !output) || !written || input_size > UINT_MAX || output_capacity > UINT_MAX) {
        return 0;
    }
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (deflateInit2(&stream, level, Z_DEFLATED, window, 8, strategy) != Z_OK) {
        return 0;
    }
    stream.next_in = (Bytef *)input;
    stream.avail_in = (uInt)input_size;
    stream.next_out = output;
    stream.avail_out = (uInt)output_capacity;
    int status = deflate(&stream, Z_FINISH);
    int valid = status == Z_STREAM_END && stream.avail_in == 0;
    if (valid) {
        *written = (size_t)stream.total_out;
    }
    deflateEnd(&stream);
    return valid;
}

int telegram_zlib_inflate(const uint8_t *input, size_t input_size, uint8_t *output, size_t output_capacity, int window, size_t *written) {
    if ((input_size && !input) || (output_capacity && !output) || !written || input_size > UINT_MAX || output_capacity > UINT_MAX) {
        return 0;
    }
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (inflateInit2(&stream, window) != Z_OK) {
        return 0;
    }
    stream.next_in = (Bytef *)input;
    stream.avail_in = (uInt)input_size;
    stream.next_out = output;
    stream.avail_out = (uInt)output_capacity;
    int status = inflate(&stream, Z_FINISH);
    int valid = status == Z_STREAM_END && stream.avail_in == 0;
    if (valid) {
        *written = (size_t)stream.total_out;
    }
    inflateEnd(&stream);
    return valid;
}

int telegram_zlib_inflate_fit(const uint8_t *input, size_t input_size, uint8_t *output, size_t output_capacity, int window, size_t *written) {
    if ((input_size && !input) || (output_capacity && !output) || !written || input_size > UINT_MAX || output_capacity > UINT_MAX) {
        return 0;
    }
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (inflateInit2(&stream, window) != Z_OK) {
        return 0;
    }
    stream.next_in = (Bytef *)input;
    stream.avail_in = (uInt)input_size;
    stream.next_out = output;
    stream.avail_out = (uInt)output_capacity;
    int status = inflate(&stream, Z_FINISH);
    int result = 0;
    if (status == Z_STREAM_END && stream.avail_in == 0) {
        *written = (size_t)stream.total_out;
        result = 1;
    } else if ((status == Z_BUF_ERROR || status == Z_OK) && stream.avail_out == 0) {
        result = -1;
    }
    inflateEnd(&stream);
    return result;
}
