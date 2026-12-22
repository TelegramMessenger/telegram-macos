#ifndef IMAGE_DECODE_WEBP_DECODER_H
#define IMAGE_DECODE_WEBP_DECODER_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct ImageDecodeWebPDecoder ImageDecodeWebPDecoder;

ImageDecodeWebPDecoder *_Nullable ImageDecodeWebPDecoderCreateNoCopy(const uint8_t *_Nullable bytes, size_t length);
ImageDecodeWebPDecoder *_Nullable ImageDecodeWebPDecoderCreateCopy(const uint8_t *_Nullable bytes, size_t length);
void ImageDecodeWebPDecoderRelease(ImageDecodeWebPDecoder *_Nullable decoder);

size_t ImageDecodeWebPDecoderWidth(const ImageDecodeWebPDecoder *_Nonnull decoder);
size_t ImageDecodeWebPDecoderHeight(const ImageDecodeWebPDecoder *_Nonnull decoder);
size_t ImageDecodeWebPDecoderFrameCount(const ImageDecodeWebPDecoder *_Nonnull decoder);
size_t ImageDecodeWebPDecoderDecodedFrameCount(const ImageDecodeWebPDecoder *_Nonnull decoder);
double ImageDecodeWebPDecoderFrameDuration(const ImageDecodeWebPDecoder *_Nonnull decoder, size_t index);
bool ImageDecodeWebPDecoderCopyFrame(ImageDecodeWebPDecoder *_Nonnull decoder, size_t index, uint8_t *_Nonnull destination, size_t capacity);

size_t ImageDecodeWebPDecoderAllocationBytes(const ImageDecodeWebPDecoder *_Nonnull decoder);
size_t ImageDecodeWebPDecoderAllocationPeak(const ImageDecodeWebPDecoder *_Nonnull decoder);
size_t ImageDecodeWebPDecoderAllocationLimit(const ImageDecodeWebPDecoder *_Nonnull decoder);
bool ImageDecodeWebPDecoderAllocationLimitExceeded(const ImageDecodeWebPDecoder *_Nonnull decoder);

#endif
