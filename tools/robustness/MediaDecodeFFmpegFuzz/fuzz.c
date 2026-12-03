#include "MediaDecodeFFmpeg.h"
#include "FuzzDriver.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>

typedef struct { const uint8_t *data; size_t size; } Memory;

static int32_t memoryRead(void *context, int64_t offset, uint8_t *destination, int32_t count) {
    Memory *memory = context;
    if (offset < 0 || count < 0) return -1;
    if ((uint64_t)offset >= memory->size) return 0;
    size_t available = memory->size - (size_t)offset;
    size_t n = (size_t)count < available ? (size_t)count : available;
    memcpy(destination, memory->data + offset, n);
    return (int32_t)n;
}

static void drain(MDDecoder *decoder) {
    MDMediaInfo info = MDDecoderGetInfo(decoder);
    (void)info;
    for (int i = 0; i < 8; i++) {
        MDDecodedFrame frame;
        memset(&frame, 0, sizeof frame);
        int32_t status = MDDecoderRead(decoder, &frame);
        if (status == MDDecodeFrame) MDDecodedFrameRelease(&frame);
        if (status != MDDecodeFrame && status != MDDecodeBackpressure) break;
    }
    MDDecoderSeek(decoder, 0, 1000);
    MDDecodedFrame frame;
    memset(&frame, 0, sizeof frame);
    if (MDDecoderRead(decoder, &frame) == MDDecodeFrame) MDDecodedFrameRelease(&frame);
}

static int target(const uint8_t *data, size_t size) {
    if (size < 2) return 0;
    uint8_t mode = data[0];
    Memory memory = {data + 1, size - 1};
    if (mode & 4) {
        char path[64];
        snprintf(path, sizeof path, "/tmp/mdffmpeg-fuzz-%d.bin", getpid());
        int fd = open(path, O_CREAT | O_TRUNC | O_WRONLY, 0600);
        if (fd < 0) return 0;
        write(fd, memory.data, memory.size);
        close(fd);
        fd = open(path, O_RDONLY);
        if (fd >= 0) {
            MDMediaTiming timing;
            memset(&timing, 0, sizeof timing);
            MDProbeTiming(fd, &timing);
            lseek(fd, 0, SEEK_SET);
            MDDecoder *decoder = MDDecoderOpenWithOptions(fd, (mode & 1) != 0, false, (mode & 2) != 0);
            if (decoder) { drain(decoder); MDDecoderClose(decoder); }
            close(fd);
        }
        unlink(path);
        return 0;
    }
    MDDecoder *decoder = MDDecoderOpenInputWithOptions(&memory, (int64_t)memory.size, memoryRead, (mode & 1) != 0, false, (mode & 2) != 0);
    if (decoder) { drain(decoder); MDDecoderClose(decoder); }
    return 0;
}

int main(int argc, char **argv) {
    return FuzzMain(argc, argv, target);
}
