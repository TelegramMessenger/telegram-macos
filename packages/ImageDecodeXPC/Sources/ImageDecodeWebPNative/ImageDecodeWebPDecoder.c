#include "ImageDecodeWebPDecoder.h"
#include "ImageDecodeWebPBudget.h"
#include "decode.h"
#include "demux.h"
#include <stdlib.h>
#include <string.h>

struct ImageDecodeWebPDecoder {
    WebPData input;
    uint8_t *ownedBytes;
    WebPAnimDecoder *animation;
    WebPDemuxer *demux;
    ImageDecodeWebPBudget *budget;
    size_t metadataBudget;
    size_t width;
    size_t height;
    size_t frameCount;
    size_t nextFrame;
    size_t decodedFrameCount;
};

ImageDecodeWebPDecoder *ImageDecodeWebPDecoderCreateNoCopy(const uint8_t *bytes, size_t length) {
    if (length > (SIZE_MAX - 65536) / 8) return NULL;
    ImageDecodeWebPDecoder *decoder = calloc(1, sizeof(*decoder));
    if (decoder == NULL) return NULL;
    decoder->input = (WebPData){bytes, length};
    decoder->metadataBudget = length * 8 + 65536;
    decoder->budget = ImageDecodeWebPBudgetCreate(decoder->metadataBudget);
    if (decoder->budget == NULL) {
        ImageDecodeWebPDecoderRelease(decoder);
        return NULL;
    }
    ImageDecodeWebPBudget *previous = ImageDecodeWebPBudgetBegin(decoder->budget, decoder->metadataBudget);
    decoder->demux = WebPDemux(&decoder->input);
    ImageDecodeWebPBudgetEnd(previous);
    if (decoder->demux == NULL || ImageDecodeWebPBudgetInvalidFree(decoder->budget)) {
        ImageDecodeWebPDecoderRelease(decoder);
        return NULL;
    }
    size_t width = decoder->width = WebPDemuxGetI(decoder->demux, WEBP_FF_CANVAS_WIDTH);
    size_t height = decoder->height = WebPDemuxGetI(decoder->demux, WEBP_FF_CANVAS_HEIGHT);
    size_t frameCount = decoder->frameCount = WebPDemuxGetI(decoder->demux, WEBP_FF_FRAME_COUNT);
    if (width == 0 || height == 0 || width > 16384 || height > 16384 || width * height > 16777216 || frameCount == 0 || frameCount > 4096) {
        ImageDecodeWebPDecoderRelease(decoder);
        return NULL;
    }
    return decoder;
}

ImageDecodeWebPDecoder *ImageDecodeWebPDecoderCreateCopy(const uint8_t *bytes, size_t length) {
    if (bytes == NULL || length == 0) return NULL;
    uint8_t *copy = malloc(length);
    if (copy == NULL) return NULL;
    memcpy(copy, bytes, length);
    ImageDecodeWebPDecoder *decoder = ImageDecodeWebPDecoderCreateNoCopy(copy, length);
    if (decoder == NULL) {
        free(copy);
        return NULL;
    }
    decoder->ownedBytes = copy;
    return decoder;
}

static void ImageDecodeWebPDecoderReset(ImageDecodeWebPDecoder *decoder) {
    if (decoder->animation != NULL) WebPAnimDecoderDelete(decoder->animation);
    decoder->animation = NULL;
    decoder->nextFrame = 0;
}

void ImageDecodeWebPDecoderRelease(ImageDecodeWebPDecoder *decoder) {
    if (decoder == NULL) return;
    ImageDecodeWebPDecoderReset(decoder);
    if (decoder->demux != NULL) WebPDemuxDelete(decoder->demux);
    ImageDecodeWebPBudgetRelease(decoder->budget);
    free(decoder->ownedBytes);
    free(decoder);
}

size_t ImageDecodeWebPDecoderWidth(const ImageDecodeWebPDecoder *decoder) { return decoder->width; }
size_t ImageDecodeWebPDecoderHeight(const ImageDecodeWebPDecoder *decoder) { return decoder->height; }
size_t ImageDecodeWebPDecoderFrameCount(const ImageDecodeWebPDecoder *decoder) { return decoder->frameCount; }
size_t ImageDecodeWebPDecoderDecodedFrameCount(const ImageDecodeWebPDecoder *decoder) { return decoder->decodedFrameCount; }
size_t ImageDecodeWebPDecoderAllocationBytes(const ImageDecodeWebPDecoder *decoder) { return ImageDecodeWebPBudgetBytes(decoder->budget); }
size_t ImageDecodeWebPDecoderAllocationPeak(const ImageDecodeWebPDecoder *decoder) { return ImageDecodeWebPBudgetPeak(decoder->budget); }
size_t ImageDecodeWebPDecoderAllocationLimit(const ImageDecodeWebPDecoder *decoder) { return ImageDecodeWebPBudgetLimit(decoder->budget); }
bool ImageDecodeWebPDecoderAllocationLimitExceeded(const ImageDecodeWebPDecoder *decoder) { return ImageDecodeWebPBudgetExceeded(decoder->budget); }

double ImageDecodeWebPDecoderFrameDuration(const ImageDecodeWebPDecoder *decoder, size_t index) {
    WebPIterator frame;
    if (index >= decoder->frameCount || !WebPDemuxGetFrame(decoder->demux, (int)index + 1, &frame)) return 0;
    double duration = frame.duration / 1000.0;
    WebPDemuxReleaseIterator(&frame);
    return duration;
}

static bool ImageDecodeWebPDecoderCopyAdmittedFrame(ImageDecodeWebPDecoder *decoder, size_t index, uint8_t *destination) {
    if (decoder->animation == NULL) {
        WebPAnimDecoderOptions options;
        if (!WebPAnimDecoderOptionsInit(&options)) return false;
        options.color_mode = MODE_bgrA;
        options.use_threads = 0;
        decoder->animation = WebPAnimDecoderNew(&decoder->input, &options);
        if (decoder->animation == NULL) return false;
    }
    if (index < decoder->nextFrame) {
        WebPAnimDecoderReset(decoder->animation);
        decoder->nextFrame = 0;
    }
    uint8_t *pixels = NULL;
    int timestamp = 0;
    while (decoder->nextFrame <= index) {
        if (!WebPAnimDecoderGetNext(decoder->animation, &pixels, &timestamp)) return false;
        decoder->nextFrame += 1;
        decoder->decodedFrameCount += 1;
    }
    memcpy(destination, pixels, decoder->width * decoder->height * 4);
    return true;
}

bool ImageDecodeWebPDecoderCopyFrame(ImageDecodeWebPDecoder *decoder, size_t index, uint8_t *destination, size_t capacity) {
    size_t pixelCount = decoder->width * decoder->height;
    if (index >= decoder->frameCount || capacity != pixelCount * 4) return false;
    ImageDecodeWebPBudget *previous = ImageDecodeWebPBudgetBegin(decoder->budget, decoder->metadataBudget + pixelCount * 36);
    bool copied = ImageDecodeWebPDecoderCopyAdmittedFrame(decoder, index, destination);
    if (ImageDecodeWebPBudgetInvalidFree(decoder->budget) || ImageDecodeWebPBudgetBytes(decoder->budget) > decoder->metadataBudget + pixelCount * 12) copied = false;
    if (!copied || decoder->frameCount == 1) ImageDecodeWebPDecoderReset(decoder);
    ImageDecodeWebPBudgetEnd(previous);
    return copied;
}
