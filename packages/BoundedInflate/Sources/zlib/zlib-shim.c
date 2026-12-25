#include "zlib-shim.h"

#include <limits.h>
#include <stdlib.h>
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

int telegram_zlib_inflate_bounded(const uint8_t *input, size_t input_size, int window, size_t maximum_output_size, uint8_t **output, size_t *written) {
    if ((input_size && !input) || !output || !written || input_size > UINT_MAX || maximum_output_size >= SIZE_MAX) {
        return 0;
    }
    *output = NULL;
    *written = 0;
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (inflateInit2(&stream, window) != Z_OK) {
        return 0;
    }
    stream.next_in = (Bytef *)input;
    stream.avail_in = (uInt)input_size;
    size_t limit = maximum_output_size + 1;
    size_t initial = input_size > SIZE_MAX / 4 ? limit : input_size * 4;
    if (initial < 16384) {
        initial = 16384;
    }
    size_t capacity = initial < limit ? initial : limit;
    uint8_t *buffer = malloc(capacity);
    if (!buffer) {
        inflateEnd(&stream);
        return 0;
    }
    while (1) {
        stream.next_out = buffer + stream.total_out;
        size_t room = capacity - (size_t)stream.total_out;
        stream.avail_out = (uInt)(room > UINT_MAX ? UINT_MAX : room);
        int status = inflate(&stream, Z_FINISH);
        if (stream.total_out > maximum_output_size) {
            break;
        }
        if (status == Z_STREAM_END) {
            if (stream.avail_in != 0) {
                break;
            }
            size_t count = (size_t)stream.total_out;
            inflateEnd(&stream);
            if (count == 0) {
                free(buffer);
                return 1;
            }
            *output = buffer;
            *written = count;
            return 1;
        }
        if ((status != Z_BUF_ERROR && status != Z_OK) || stream.avail_out != 0 || capacity >= limit) {
            break;
        }
        size_t next = capacity > limit / 2 ? limit : capacity * 2;
        uint8_t *grown = realloc(buffer, next);
        if (!grown) {
            break;
        }
        buffer = grown;
        capacity = next;
    }
    free(buffer);
    inflateEnd(&stream);
    return 0;
}
