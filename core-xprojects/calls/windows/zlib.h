#pragma once

#define MAX_MEM_LEVEL 9
#define MAX_WBITS 15
#define Z_NO_FLUSH 0
#define Z_NULL 0
#define Z_OK 0
#define Z_STREAM_END 1
#define Z_SYNC_FLUSH 2
#define Z_FINISH 4
#define Z_DEFLATED 8
#define Z_DEFAULT_STRATEGY 0
#define deflateInit2(stream, level, method, bits, memory, strategy) deflateInit2_(stream, level, method, bits, memory, strategy, "1", sizeof(z_stream))
#define inflateInit2(stream, bits) inflateInit2_(stream, bits, "1", sizeof(z_stream))

extern "C" {

typedef unsigned char Bytef;
typedef unsigned int uInt;
typedef unsigned long uLong;

typedef struct {
    const Bytef *next_in;
    uInt avail_in;
    uLong total_in;
    Bytef *next_out;
    uInt avail_out;
    uLong total_out;
    const char *msg;
    void *state;
    void *(*zalloc)(void *, uInt, uInt);
    void (*zfree)(void *, void *);
    void *opaque;
    int data_type;
    uLong adler;
    uLong reserved;
} z_stream;

int deflateInit2_(z_stream *stream, int level, int method, int bits, int memory, int strategy, const char *version, int size);
int deflate(z_stream *stream, int flush);
int deflateEnd(z_stream *stream);
int inflateInit2_(z_stream *stream, int bits, const char *version, int size);
int inflate(z_stream *stream, int flush);
int inflateEnd(z_stream *stream);
uLong crc32(uLong checksum, const Bytef *bytes, uInt count);

}
