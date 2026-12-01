#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/imgutils.h>
#include <CoreVideo/CoreVideo.h>
#include <IOSurface/IOSurface.h>
#include <assert.h>
#include <stdio.h>
#include <unistd.h>
#include <fcntl.h>

static int parity;
static int hardwareCalls;
static int64_t workingBytes;
static bool reserveWorking(void *context, int64_t bytes) { (void)context; workingBytes = bytes; return false; }
static uint64_t frameHash;
static bool keyFrame;
static int64_t framePTS;
static int softwareDevice(AVBufferRef **device, enum AVHWDeviceType type, const char *name, AVDictionary *options, int flags);
#define av_hwdevice_ctx_create softwareDevice
static int synthetic;
static int packets;
static int flushes;
static CVPixelBufferRef decodedBuffer;
static int receiveFrame(AVCodecContext *codec, AVFrame *frame);
static int sendPacket(AVCodecContext *codec, const AVPacket *packet);
#define avcodec_receive_frame receiveFrame
#define avcodec_send_packet sendPacket
static int parserCalls;
static int probeCalls;
static int rejectParser;
static int sourceReads;
static int parse(AVFormatContext **format, const char *url, const AVInputFormat *input, AVDictionary **options);
static int probe(AVFormatContext *format, AVDictionary **options);
static IOSurfaceRef fakeSurface(CVPixelBufferRef buffer) { return (IOSurfaceRef)buffer; }
static uint32_t fakeSurfaceID(IOSurfaceRef surface) { return (uint32_t)((uintptr_t)surface >> 4); }
static size_t fakeSurfaceBytes(IOSurfaceRef surface) { return CVPixelBufferGetDataSize((CVPixelBufferRef)surface); }
#define IOSurfaceGetID fakeSurfaceID
#define IOSurfaceGetAllocSize fakeSurfaceBytes
#define avformat_open_input parse
#define avformat_find_stream_info probe
#define CVPixelBufferGetIOSurface fakeSurface
static int poolAllocations;
static CVReturn trackedPoolAllocation(CFAllocatorRef, CVPixelBufferPoolRef, CFDictionaryRef, CVPixelBufferRef *);
#define CVPixelBufferPoolCreatePixelBufferWithAuxAttributes trackedPoolAllocation
static CVReturn ordinaryPool(CFAllocatorRef allocator, CFDictionaryRef poolAttributes, CFDictionaryRef attributes, CVPixelBufferPoolRef *pool);
#define CVPixelBufferPoolCreate ordinaryPool
#include "MediaDecodeFFmpeg.c"
#undef CVPixelBufferPoolCreate
#undef CVPixelBufferPoolCreatePixelBufferWithAuxAttributes
static CVReturn trackedPoolAllocation(CFAllocatorRef allocator, CVPixelBufferPoolRef pool, CFDictionaryRef options, CVPixelBufferRef *buffer) {
    CVReturn result = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(allocator, pool, options, buffer);
    if (result == kCVReturnSuccess) poolAllocations++;
    return result;
}
#undef avformat_open_input
#undef avformat_find_stream_info
#undef CVPixelBufferGetIOSurface
#undef avcodec_receive_frame
#undef avcodec_send_packet
#undef av_hwdevice_ctx_create

static CVReturn ordinaryPool(CFAllocatorRef allocator, CFDictionaryRef poolAttributes, CFDictionaryRef attributes, CVPixelBufferPoolRef *pool) {
    CFMutableDictionaryRef copy = CFDictionaryCreateMutableCopy(NULL, 0, attributes);
    CFDictionaryRemoveValue(copy, kCVPixelBufferIOSurfacePropertiesKey);
    CVReturn result = CVPixelBufferPoolCreate(allocator, poolAttributes, copy, pool);
    CFRelease(copy);
    return result;
}
static int softwareDevice(AVBufferRef **device, enum AVHWDeviceType type, const char *name, AVDictionary *options, int flags) {
    hardwareCalls++;
    return parity ? AVERROR(ENOSYS) : av_hwdevice_ctx_create(device, type, name, options, flags);
}
static int receiveFrame(AVCodecContext *codec, AVFrame *frame) {
    if (!synthetic) {
        int result = avcodec_receive_frame(codec, frame);
        if (result == 0 && parity) {
            keyFrame = (frame->flags & AV_FRAME_FLAG_KEY) != 0;
            framePTS = frame->best_effort_timestamp;
            frameHash = UINT64_C(14695981039346656037);
            const AVPixFmtDescriptor *format = av_pix_fmt_desc_get(frame->format);
            assert(format);
            for (int plane = 0; plane < av_pix_fmt_count_planes(frame->format); plane++) {
                int rows = plane == 1 || plane == 2 ? AV_CEIL_RSHIFT(frame->height, format->log2_chroma_h) : frame->height;
                int columns = av_image_get_linesize(frame->format, frame->width, plane);
                for (int row = 0; row < rows; row++) for (int column = 0; column < columns; column++) {
                    frameHash = (frameHash ^ frame->data[plane][row * frame->linesize[plane] + column]) * UINT64_C(1099511628211);
                }
            }
        }
        return result;
    }
    if (packets < 2 && !flushes) return AVERROR(EAGAIN);
    frame->width = frame->height = 16;
    frame->format = AV_PIX_FMT_VIDEOTOOLBOX;
    frame->data[3] = (uint8_t *)decodedBuffer;
    frame->pts = frame->best_effort_timestamp = 0;
    frame->duration = 1;
    return 0;
}
static int sendPacket(AVCodecContext *codec, const AVPacket *packet) {
    if (!synthetic) return avcodec_send_packet(codec, packet);
    if (packet) packets++; else flushes++;
    return 0;
}

static int parse(AVFormatContext **format, const char *url, const AVInputFormat *input, AVDictionary **options) {
    parserCalls++;
    int result = rejectParser ? AVERROR_INVALIDDATA : avformat_open_input(format, url, input, options);
    return result;
}
static int probe(AVFormatContext *format, AVDictionary **options) {
    probeCalls++;
    return avformat_find_stream_info(format, options);
}
static int readFile(void *context, int64_t offset, uint8_t *bytes, int32_t count) {
    sourceReads++;
    return (int)pread(*(int *)context, bytes, count, offset);
}

static int reservedOutputs;
static int releasedOutputs;
static int64_t reservedOutputBytes;
static int64_t pendingOutputBytes;
static struct { uint32_t surface; int references; int64_t bytes; } outputReservations[64];
static bool allowWorking(void *context, int64_t bytes) { (void)context; workingBytes = bytes; return true; }
static bool reserveOutput(void *context, uint32_t surface, int64_t bytes) {
    assert(context && bytes > 0);
    if (!surface) {
        assert(!pendingOutputBytes);
        if (reservedOutputBytes + bytes > *(int64_t *)context) return false;
        pendingOutputBytes = bytes;
        return true;
    }
    if (pendingOutputBytes) { assert(bytes <= pendingOutputBytes); pendingOutputBytes = 0; }
    int available = -1;
    for (int index = 0; index < 64; index++) {
        if (outputReservations[index].surface == surface) {
            outputReservations[index].references++;
            reservedOutputs++;
            return true;
        }
        if (!outputReservations[index].surface) available = index;
    }
    if (available < 0 || reservedOutputBytes + bytes > *(int64_t *)context) return false;
    outputReservations[available].surface = surface;
    outputReservations[available].references = 1;
    outputReservations[available].bytes = bytes;
    reservedOutputs++;
    reservedOutputBytes += bytes;
    return true;
}
static void releaseOutput(void *context, uint32_t surface) {
    assert(context);
    if (!surface) { pendingOutputBytes = 0; return; }
    releasedOutputs++;
    for (int index = 0; index < 64; index++) if (outputReservations[index].surface == surface) {
        if (--outputReservations[index].references == 0) {
            reservedOutputBytes -= outputReservations[index].bytes;
            outputReservations[index].surface = 0;
        }
        return;
    }
    assert(false);
}
static void verifyStreamBudget(const char *path) {
    int fd = open(path, O_RDONLY);
    assert(fd >= 0);
    int64_t limit = INT64_MAX;
    MDDecoder *denied = MDDecoderOpenWithBudget(fd, true, false, false, &limit, reserveWorking);
    assert(!denied && workingBytes > 0);
    MDDecoder *decoder = MDDecoderOpenWithBudget(fd, true, false, false, &limit, allowWorking);
    assert(decoder && workingBytes >= (int64_t)decoder->info.width * decoder->info.height * 32);
    assert(decoder->codec->max_pixels >= (int64_t)((decoder->info.width + 31) & ~31) * ((decoder->info.height + 31) & ~31));
    MDDecoderSetOutputBudget(decoder, &limit, reserveOutput, releaseOutput);
    MDDecodedFrame frame = {0};
    assert(MDDecoderRead(decoder, &frame) == MDDecodeFrame);
    int64_t firstPTS = frame.pts;
    int64_t frameBytes = CVPixelBufferGetDataSize(frame.pixelBuffer);
    MDDecodedFrameRelease(&frame);
    assert(reservedOutputBytes == frameBytes);
    limit = frameBytes;
    for (int index = 0; index < 8; index++) {
        assert(MDDecoderRead(decoder, &frame) == MDDecodeFrame);
        MDDecodedFrameRelease(&frame);
    }
    assert(reservedOutputBytes <= frameBytes * 2);
    limit = INT64_MAX;
    assert(MDDecoderRead(decoder, &frame) == MDDecodeFrame);
    releaseOutputPool(decoder);
    assert(reservedOutputBytes == frameBytes);
    MDDecodedFrameRelease(&frame);
    assert(reservedOutputBytes == 0);
    assert(releasedOutputs == reservedOutputs);
    limit = 0;
    releaseOutputPool(decoder);
    int allocationsBeforeDenial = poolAllocations;
    assert(MDDecoderRead(decoder, &frame) == MDDecodeBackpressure);
    assert(!frame.pixelBuffer && decoder->pendingFrame);
    assert(poolAllocations == allocationsBeforeDenial);
    limit = INT64_MAX;
    assert(MDDecoderRead(decoder, &frame) == MDDecodeFrame && frame.pts > firstPTS);
    MDDecodedFrameRelease(&frame);
    MDDecoderClose(decoder);
    assert(releasedOutputs == reservedOutputs);
    close(fd);
}

int main(int argc, char **argv) {
    assert(argc >= 3);
    int failures = 0;
    if (strcmp(argv[1], "grid-resident") == 0) {
        MDDecoder *decoders[30] = {0};
        MDDecodedFrame frames[30][6] = {0};
        int fd = open(argv[2], O_RDONLY);
        int64_t limit = INT64_MAX;
        int64_t before = MDDecoderResidentBytes(), peak = before;
        int64_t reserved = 0;
        for (int index = 0; index < 30; index++) {
            decoders[index] = MDDecoderOpenWithBudget(fd, true, false, false, &limit, allowWorking);
            assert(decoders[index]);
            reserved += workingBytes;
        }
        int decoded = 0;
        for (int number = 0; number < 24; number++) {
            for (int index = 0; index < 30; index++) {
                MDDecodedFrame *frame = &frames[index][number % 6];
                MDDecodedFrameRelease(frame);
                assert(MDDecoderRead(decoders[index], frame) == MDDecodeFrame);
                decoded++;
            }
            int64_t resident = MDDecoderResidentBytes();
            if (resident > peak) peak = resident;
        }
        for (int index = 0; index < 30; index++) {
            for (int frame = 0; frame < 6; frame++) MDDecodedFrameRelease(&frames[index][frame]);
            MDDecoderClose(decoders[index]);
        }
        close(fd);
        MDDecoderReclaimMemory();
        printf("native grid: %d frames, six retained per stream, working %lld KiB, RSS before/peak/reclaimed %lld/%lld/%lld KiB\n", decoded, reserved / 1024, before / 1024, peak / 1024, MDDecoderResidentBytes() / 1024);
        assert(peak <= 448 * 1024 * 1024);
    } else if (strcmp(argv[1], "stream-grid-budget") == 0) {
        int fd = open(argv[2], O_RDONLY);
        int64_t limit = INT64_MAX;
        MDDecoder *decoder = MDDecoderOpenWithBudget(fd, true, false, false, &limit, allowWorking);
        assert(decoder);
        MDDecodedFrame frame = {0};
        assert(MDDecoderRead(decoder, &frame) == MDDecodeFrame);
        int64_t paddedPixels = (int64_t)(((decoder->info.width + 7) & ~7) + 64) * (((decoder->info.height + 7) & ~7) + 64);
        assert(workingBytes >= paddedPixels * 27 + 2 * 1024 * 1024);
        assert(30 * (workingBytes + 6 * (int64_t)CVPixelBufferGetDataSize(frame.pixelBuffer)) <= 432 * 1024 * 1024);
        MDDecodedFrameRelease(&frame);
        MDDecoderClose(decoder);
        close(fd);
    } else if (strcmp(argv[1], "stream-budget") == 0) {
        verifyStreamBudget(argv[2]);
    } else if (strcmp(argv[1], "padding") == 0) {
        uint8_t stsd[102] = {0};
        stsd[3] = sizeof(stsd);
        memcpy(stsd + 4, "stsd", 4);
        stsd[15] = 1;
        stsd[19] = 86;
        memcpy(stsd + 20, "avc1", 4);
        stsd[48] = stsd[50] = 16;
        MDThumbnailInput input = {0};
        assert(thumbnail_boxes(&input, stsd, sizeof(stsd), 0));
        assert(input.maximumPixels == 4224 * 4224);
        stsd[51] = 1;
        assert(!thumbnail_boxes(&input, stsd, sizeof(stsd), 0));
    } else if (strcmp(argv[1], "prores") == 0) {
        assert(avcodec_find_decoder(AV_CODEC_ID_PRORES));
        const enum AVPixelFormat formats[] = {AV_PIX_FMT_YUV422P10LE, AV_PIX_FMT_YUV444P12LE, AV_PIX_FMT_YUVA444P12LE};
        for (unsigned index = 0; index < sizeof(formats) / sizeof(formats[0]); index++) {
            AVFrame *source = av_frame_alloc();
            source->format = formats[index];
            source->width = source->height = 16;
            assert(av_frame_get_buffer(source, 32) == 0);
            const AVPixFmtDescriptor *description = av_pix_fmt_desc_get(source->format);
            for (int plane = 0; plane < description->nb_components; plane++) for (int row = 0; row < 16; row++) {
                uint16_t *pixels = (uint16_t *)(source->data[plane] + row * source->linesize[plane]);
                for (int column = 0; column < ((plane == 1 || plane == 2) ? 16 >> description->log2_chroma_w : 16); column++) pixels[column] = plane == 3 ? (1 << description->comp[plane].depth) - 1 : (plane ? 128 : 100) << (description->comp[plane].depth - 8);
            }
            CVPixelBufferRef output = NULL;
            assert(CVPixelBufferCreate(NULL, 16, 16, kCVPixelFormatType_4444AYpCbCr16, NULL, &output) == kCVReturnSuccess);
            assert(copy_thumbnail_high_depth(output, source));
            CVPixelBufferLockBaseAddress(output, kCVPixelBufferLock_ReadOnly);
            const uint16_t *pixels = CVPixelBufferGetBaseAddress(output);
            assert(pixels[0] == 65535 && pixels[1] == 25600 && pixels[2] == 32768 && pixels[3] == 32768);
            CVPixelBufferUnlockBaseAddress(output, kCVPixelBufferLock_ReadOnly);
            CVPixelBufferRelease(output);
            if (description->log2_chroma_w == 1 && description->nb_components == 3) {
                assert(CVPixelBufferCreate(NULL, 16, 16, kCVPixelFormatType_422YpCbCr16, NULL, &output) == kCVReturnSuccess);
                assert(copy_thumbnail_high_depth(output, source));
                CVPixelBufferLockBaseAddress(output, kCVPixelBufferLock_ReadOnly);
                pixels = CVPixelBufferGetBaseAddress(output);
                assert(pixels[0] == 32768 && pixels[1] == 25600 && pixels[2] == 32768 && pixels[3] == 25600);
                CVPixelBufferUnlockBaseAddress(output, kCVPixelBufferLock_ReadOnly);
                CVPixelBufferRelease(output);
            }
            av_frame_free(&source);
        }
    } else if (strcmp(argv[1], "color") == 0) {
        CVPixelBufferRef buffer = NULL;
        assert(CVPixelBufferCreate(NULL, 16, 16, kCVPixelFormatType_32BGRA, NULL, &buffer) == kCVReturnSuccess);
        MDThumbnailInput input = {0};
        MDDecoder decoder = {0};
        decoder.thumbnailInput = &input;
        AVFrame *frame = av_frame_alloc();
        frame->format = AV_PIX_FMT_VIDEOTOOLBOX;
        frame->width = frame->height = 16;
        frame->data[3] = (uint8_t *)buffer;
        frame->colorspace = AVCOL_SPC_BT709;
        frame->color_primaries = AVCOL_PRI_BT709;
        frame->color_trc = AVCOL_TRC_BT709;
        frame->chroma_location = AVCHROMA_LOC_LEFT;
        CVPixelBufferRef output = convert_video(&decoder, frame);
        assert(output);
        CFTypeRef chroma = CVBufferGetAttachment(output, kCVImageBufferChromaLocationTopFieldKey, NULL);
        assert(chroma && CFEqual(chroma, kCVImageBufferChromaLocation_Left));
        CFTypeRef matrix = CVBufferGetAttachment(output, kCVImageBufferYCbCrMatrixKey, NULL);
        if (!matrix || !CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)) failures++;
        printf("hardware frame carries BT.709 matrix: %s\n", failures ? "FAIL" : "PASS");
        CVPixelBufferRelease(output);
        CVBufferRemoveAllAttachments(buffer);
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
        frame->colorspace = AVCOL_SPC_UNSPECIFIED;
        frame->color_primaries = AVCOL_PRI_UNSPECIFIED;
        frame->color_trc = AVCOL_TRC_UNSPECIFIED;
        output = convert_video(&decoder, frame);
        assert(output);
        assert(CFEqual(CVBufferGetAttachment(output, kCVImageBufferYCbCrMatrixKey, NULL), kCVImageBufferYCbCrMatrix_ITU_R_709_2));
        assert(CVBufferGetAttachment(output, kCVImageBufferTransferFunctionKey, NULL) == NULL);
        CVPixelBufferRelease(output);
        CVPixelBufferRelease(buffer);
        av_frame_free(&frame);
    } else {
        rejectParser = strcmp(argv[1], "reject") == 0;
        parity = strcmp(argv[1], "parity") == 0 || strcmp(argv[1], "production") == 0 || strcmp(argv[1], "sync") == 0;
        for (int i = 2; i < argc; i++) {
            int fd = open(argv[i], O_RDONLY);
            assert(fd >= 0);
            struct stat info;
            assert(fstat(fd, &info) == 0);
            parserCalls = probeCalls = sourceReads = 0;
#ifdef THUMBNAIL_BASELINE
            MDDecoder *decoder = MDDecoderOpenInputWithOptions(&fd, info.st_size, readFile, true, false, false);
#else
            MDDecoder *decoder = MDDecoderOpenThumbnailInput(&fd, info.st_size, readFile);
#endif
            if (strcmp(argv[1], "software") == 0) assert(hardwareCalls == 0);
            if (strcmp(argv[1], "budget") == 0) {
                MDDecoderClose(decoder);
                parserCalls = 0;
                decoder = MDDecoderOpenThumbnailInputWithBudget(&fd, info.st_size, readFile, reserveWorking);
                assert(!decoder && parserCalls == 0 && workingBytes > 0 && workingBytes < 256 * 1024 * 1024);
                printf("working reservation %lld rejected before FFmpeg parser ", (long long)workingBytes);
                rejectParser = 1;
            }
            if (rejectParser ? (decoder != NULL || parserCalls != 0) : (decoder == NULL || probeCalls != 0)) failures++;
            if (strcmp(argv[1], "drain") == 0 && decoder) {
                assert(CVPixelBufferCreate(NULL, 16, 16, kCVPixelFormatType_32BGRA, NULL, &decodedBuffer) == kCVReturnSuccess);
                synthetic = 1;
                MDDecodedFrame frame = {0};
                if (MDDecoderRead(decoder, &frame) != MDDecodeFrame || packets != 1 || flushes != 1) failures++;
                MDDecodedFrameRelease(&frame);
                CVPixelBufferRelease(decodedBuffer);
                printf("packets %d flushes %d ", packets, flushes);
                synthetic = 0;
            }
            if (strcmp(argv[1], "production") == 0 && decoder) {
                MDDecodedFrame frame = {0};
                int status = MDDecoderRead(decoder, &frame);
                assert(status == MDDecodeFrame && frame.pixelBuffer);
                CVPixelBufferRef rgb = NULL;
                assert(CVPixelBufferCreate(NULL, decoder->info.width, decoder->info.height, kCVPixelFormatType_32BGRA, NULL, &rgb) == kCVReturnSuccess);
                VTPixelTransferSessionRef transfer = NULL;
                assert(VTPixelTransferSessionCreate(NULL, &transfer) == noErr);
                assert(VTPixelTransferSessionTransferImage(transfer, frame.pixelBuffer, rgb) == noErr);
                VTPixelTransferSessionInvalidate(transfer);
                CFRelease(transfer);
                CVPixelBufferRelease(rgb);
                MDDecodedFrameRelease(&frame);
                printf("production allocation, ProRes decode and RGB transfer passed ");
            } else if (parity && decoder) {
                MDDecodedFrame frame = {0};
                frameHash = 0;
                MDDecoderRead(decoder, &frame);
                MDDecodedFrameRelease(&frame);
                uint64_t isolatedHash = frameHash;
                MDDecoder *baseline = MDDecoderOpen(fd, true, false);
                assert(baseline);
                frameHash = 0;
                do {
                    MDDecoderRead(baseline, &frame);
                    MDDecodedFrameRelease(&frame);
                } while (strcmp(argv[1], "sync") == 0 && (!keyFrame || framePTS < 0) && !baseline->failed && !baseline->draining);
                if (!frameHash || frameHash != isolatedHash) failures++;
                MDDecoderClose(baseline);
                printf("first frame bytes equal %d ", frameHash != 0 && frameHash == isolatedHash);
            }
            printf("opened %d ", decoder != NULL);
            if (!rejectParser && info.st_size <= 65536 && sourceReads != 1) failures++;
            printf("reads %d ", sourceReads);
            MDDecoderClose(decoder);
            close(fd);
            printf("%s: parser %d, probe %d\n", argv[i], parserCalls, probeCalls);
        }
    }
    return failures ? 1 : 0;
}
