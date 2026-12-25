#ifndef IMAGE_DECODE_HEIF_NATIVE_H
#define IMAGE_DECODE_HEIF_NATIVE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    int32_t width;
    int32_t height;
    int32_t chromaWidth;
    int32_t chromaHeight;
    int32_t matrix;
    bool fullRange;
} ImageDecodeHEIFPicture;

typedef struct ImageDecodeHEIFDecoder ImageDecodeHEIFDecoder;

ImageDecodeHEIFDecoder *image_decode_heif_open(bool av1, const uint8_t *configuration, size_t configurationSize, int32_t maximumWidth, int32_t maximumHeight);
bool image_decode_heif_decode(ImageDecodeHEIFDecoder *decoder, const uint8_t *data, size_t size, ImageDecodeHEIFPicture *picture);
bool image_decode_heif_copy(const ImageDecodeHEIFDecoder *decoder, int32_t width, int32_t height, uint8_t *luma, size_t lumaSize, uint8_t *blue, size_t blueSize, uint8_t *red, size_t redSize);
void image_decode_heif_close(ImageDecodeHEIFDecoder *decoder);

#endif
