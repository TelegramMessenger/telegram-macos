#include "MacVideoNative.h"
#include <Accelerate/Accelerate.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>

#pragma STDC FP_CONTRACT OFF

static void MVPixelBufferProviderRelease(void *info, const void *data, size_t size) {
    (void)data;
    (void)size;
    CVPixelBufferUnlockBaseAddress((CVPixelBufferRef)info, kCVPixelBufferLock_ReadOnly);
    CVPixelBufferRelease((CVPixelBufferRef)info);
}

CGDataProviderRef MVPixelBufferCreateDataProvider(CVPixelBufferRef buffer, size_t count) {
    if (count == 0 || CVPixelBufferIsPlanar(buffer) || count > CVPixelBufferGetDataSize(buffer)) return NULL;
    if (CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return NULL;
    const void *bytes = CVPixelBufferGetBaseAddress(buffer);
    if (!bytes) {
        CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
        return NULL;
    }
    CGDataProviderRef provider = CGDataProviderCreateWithData((void *)CVPixelBufferRetain(buffer), bytes, count, MVPixelBufferProviderRelease);
    if (!provider) {
        CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
        CVPixelBufferRelease(buffer);
    }
    return provider;
}

typedef struct {
    size_t lower;
    size_t upper;
    float fraction;
} MVSample;

static MVSample MVSampleAt(float position, size_t limit) {
    long lower = (long)floorf(position);
    long last = (long)limit - 1;
    long clampedLower = lower < last ? lower : last;
    long upper = lower + 1 < last ? lower + 1 : last;
    MVSample sample;
    sample.lower = (size_t)(clampedLower > 0 ? clampedLower : 0);
    sample.upper = (size_t)(upper > 0 ? upper : 0);
    sample.fraction = position - (float)lower;
    return sample;
}

static uint8_t MVClampedByte(float value) {
    long rounded = (long)value;
    return (uint8_t)(rounded < 0 ? 0 : (rounded > 255 ? 255 : rounded));
}

static bool MVResampleYUVLocked(CVPixelBufferRef source, CVPixelBufferRef output, float shift, bool horizontalChroma, size_t maximumSurfaceBytes) {
    size_t width = CVPixelBufferGetWidth(output), height = CVPixelBufferGetHeight(output);
    size_t sourceWidth = CVPixelBufferGetWidth(source), sourceHeight = CVPixelBufferGetHeight(source);
    size_t chromaWidth = CVPixelBufferGetWidthOfPlane(source, 1), chromaHeight = CVPixelBufferGetHeightOfPlane(source, 1);
    const uint8_t *luma = CVPixelBufferGetBaseAddressOfPlane(source, 0);
    const uint8_t *chroma = CVPixelBufferGetBaseAddressOfPlane(source, 1);
    uint8_t *destination = CVPixelBufferGetBaseAddress(output);
    if (!luma || !chroma || !destination || width == 0 || height == 0 || sourceWidth == 0 || sourceHeight == 0 || chromaWidth == 0 || chromaHeight == 0) return false;
    if (CVPixelBufferGetPlaneCount(source) != 2 || CVPixelBufferIsPlanar(output)) return false;
    if (CVPixelBufferGetWidthOfPlane(source, 0) != sourceWidth || CVPixelBufferGetHeightOfPlane(source, 0) != sourceHeight || chromaWidth != (sourceWidth + 1) / 2 || chromaHeight != (sourceHeight + 1) / 2) return false;
    size_t lumaStride = CVPixelBufferGetBytesPerRowOfPlane(source, 0), chromaStride = CVPixelBufferGetBytesPerRowOfPlane(source, 1);
    size_t destinationStride = CVPixelBufferGetBytesPerRow(output);
    size_t chromaRowBytes, destinationRowBytes, columnBytes;
    if (__builtin_mul_overflow(chromaWidth, (size_t)2, &chromaRowBytes) || __builtin_mul_overflow(width, (size_t)4, &destinationRowBytes)
        || __builtin_mul_overflow(width, 2 * sizeof(MVSample), &columnBytes)) return false;
    if (lumaStride < sourceWidth || chromaStride < chromaRowBytes || destinationStride < destinationRowBytes
        || lumaStride > maximumSurfaceBytes / sourceHeight || chromaStride > maximumSurfaceBytes / chromaHeight
        || destinationStride > CVPixelBufferGetDataSize(output) / height) return false;
    MVSample *columns = malloc(columnBytes);
    if (!columns) return false;
    for (size_t column = 0; column < width; column++) {
        float position = ((float)column + 0.5f) * (float)sourceWidth / (float)width - 0.5f;
        columns[column * 2] = MVSampleAt(position, sourceWidth);
        columns[column * 2 + 1] = MVSampleAt(position / 2.0f - shift, chromaWidth);
    }
    for (size_t row = 0; row < height; row++) {
        float position = ((float)row + 0.5f) * (float)sourceHeight / (float)height - 0.5f;
        MVSample y = MVSampleAt(position, sourceHeight);
        MVSample uv = MVSampleAt(horizontalChroma ? floorf(position / 2.0f) : position / 2.0f - shift, chromaHeight);
        const uint8_t *yTop = luma + y.lower * lumaStride, *yBottom = luma + y.upper * lumaStride;
        const uint8_t *uvTop = chroma + uv.lower * chromaStride, *uvBottom = chroma + uv.upper * chromaStride;
        uint8_t *target = destination + row * destinationStride;
        for (size_t column = 0; column < width; column++) {
            MVSample x = columns[column * 2], cx = columns[column * 2 + 1];
            float top = (float)yTop[x.lower] * (1.0f - x.fraction) + (float)yTop[x.upper] * x.fraction;
            float bottom = (float)yBottom[x.lower] * (1.0f - x.fraction) + (float)yBottom[x.upper] * x.fraction;
            target[column * 4] = 255;
            target[column * 4 + 1] = MVClampedByte(top * (1.0f - y.fraction) + bottom * y.fraction + 0.5f);
            for (size_t component = 0; component < 2; component++) {
                float chromaTop = (float)uvTop[cx.lower * 2 + component] * (1.0f - cx.fraction) + (float)uvTop[cx.upper * 2 + component] * cx.fraction;
                float chromaBottom = (float)uvBottom[cx.lower * 2 + component] * (1.0f - cx.fraction) + (float)uvBottom[cx.upper * 2 + component] * cx.fraction;
                target[column * 4 + 2 + component] = MVClampedByte(chromaTop * (1.0f - uv.fraction) + chromaBottom * uv.fraction + 0.5f);
            }
        }
    }
    free(columns);
    return true;
}

bool MVPixelBufferResampleYUV(CVPixelBufferRef source, CVPixelBufferRef output, float shift, bool horizontalChroma, size_t maximumSurfaceBytes) {
    if (CVPixelBufferLockBaseAddress(source, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return false;
    if (CVPixelBufferLockBaseAddress(output, 0) != kCVReturnSuccess) {
        CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
        return false;
    }
    bool resampled = MVResampleYUVLocked(source, output, shift, horizontalChroma, maximumSurfaceBytes);
    CVPixelBufferUnlockBaseAddress(output, 0);
    CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
    return resampled;
}

static const OSType MVAlphaPlanarFormat = 0x76306138;
static vImage_YpCbCrToARGB MVWebMConversion;
static vImage_YpCbCrToARGB MVWebMFullRangeConversion;
static bool MVWebMConversionReady;
static bool MVWebMFullRangeConversionReady;
static pthread_once_t MVWebMConversionOnce = PTHREAD_ONCE_INIT;

static void MVGenerateWebMConversions(void) {
    vImage_YpCbCrPixelRange range = { 16, 128, 235, 240, 255, 0, 255, 0 };
    MVWebMConversionReady = vImageConvert_YpCbCrToARGB_GenerateConversion(kvImage_YpCbCrToARGBMatrix_ITU_R_601_4, &range, &MVWebMConversion, kvImage420Yp8_CbCr8, kvImageARGB8888, 0) == kvImageNoError;
    vImage_YpCbCrPixelRange fullRange = { 0, 128, 255, 255, 255, 0, 255, 0 };
    MVWebMFullRangeConversionReady = vImageConvert_YpCbCrToARGB_GenerateConversion(kvImage_YpCbCrToARGBMatrix_ITU_R_601_4, &fullRange, &MVWebMFullRangeConversion, kvImage420Yp8_CbCr8, kvImageARGB8888, 0) == kvImageNoError;
}

static bool MVConvertWebM(CVPixelBufferRef buffer, const vImage_Buffer *y, const vImage_Buffer *uv, const vImage_Buffer *converted, const vImage_YpCbCrToARGB *conversion, bool alpha, bool unpremultiply, size_t sourceWidth, size_t sourceHeight) {
    const uint8_t permutation[4] = {3, 2, 1, 0};
    if (vImageConvert_420Yp8_CbCr8ToARGB8888(y, uv, converted, conversion, permutation, 255, kvImageDoNotTile) != kvImageNoError) return false;
    if (!alpha) return true;
    void *alphaBytes = CVPixelBufferGetBaseAddressOfPlane(buffer, 2);
    if (CVPixelBufferGetWidthOfPlane(buffer, 2) != sourceWidth || CVPixelBufferGetHeightOfPlane(buffer, 2) != sourceHeight || CVPixelBufferGetBytesPerRowOfPlane(buffer, 2) < sourceWidth || !alphaBytes) return false;
    vImage_Buffer alphaPlane = { alphaBytes, sourceHeight, sourceWidth, CVPixelBufferGetBytesPerRowOfPlane(buffer, 2) };
    if (vImageOverwriteChannels_ARGB8888(&alphaPlane, converted, converted, 0x1, kvImageDoNotTile) != kvImageNoError) return false;
    vImage_Error status = unpremultiply ? vImageUnpremultiplyData_RGBA8888(converted, converted, kvImageDoNotTile) : vImagePremultiplyData_RGBA8888(converted, converted, kvImageDoNotTile);
    return status == kvImageNoError;
}

static bool MVRenderWebM(CVPixelBufferRef buffer, uint8_t *output, size_t width, size_t height, size_t bytesPerRow, bool unpremultiply, bool softwareVP9) {
    size_t sourceWidth = CVPixelBufferGetWidth(buffer);
    size_t sourceHeight = CVPixelBufferGetHeight(buffer);
    OSType format = CVPixelBufferGetPixelFormatType(buffer);
    bool alpha = format == MVAlphaPlanarFormat;
    bool packed = format == kCVPixelFormatType_32BGRA || (softwareVP9 && format == kCVPixelFormatType_32ARGB);
    if (sourceWidth == 0 || sourceHeight == 0 || (!packed && format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange && format != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange && !alpha)) return false;
    vImage_Buffer target = { output, height, width, bytesPerRow };
    if (packed) {
        size_t sourceRowBytes;
        void *bytes = CVPixelBufferGetBaseAddress(buffer);
        if (__builtin_mul_overflow(sourceWidth, (size_t)4, &sourceRowBytes) || CVPixelBufferGetBytesPerRow(buffer) < sourceRowBytes || !bytes) return false;
        vImage_Buffer source = { bytes, sourceHeight, sourceWidth, CVPixelBufferGetBytesPerRow(buffer) };
        return vImageScale_ARGB8888(&source, &target, NULL, kvImageDoNotTile) == kvImageNoError;
    }
    pthread_once(&MVWebMConversionOnce, MVGenerateWebMConversions);
    bool fullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    const vImage_YpCbCrToARGB *conversion = fullRange ? (MVWebMFullRangeConversionReady ? &MVWebMFullRangeConversion : NULL) : (MVWebMConversionReady ? &MVWebMConversion : NULL);
    void *yBytes = CVPixelBufferGetPlaneCount(buffer) == (alpha ? 3 : 2) ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : NULL;
    void *uvBytes = yBytes ? CVPixelBufferGetBaseAddressOfPlane(buffer, 1) : NULL;
    if (!yBytes || !uvBytes
        || CVPixelBufferGetWidthOfPlane(buffer, 0) != sourceWidth || CVPixelBufferGetHeightOfPlane(buffer, 0) != sourceHeight
        || CVPixelBufferGetWidthOfPlane(buffer, 1) != (sourceWidth + 1) / 2 || CVPixelBufferGetHeightOfPlane(buffer, 1) != (sourceHeight + 1) / 2
        || CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) < sourceWidth || CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) < (sourceWidth + 1) / 2 * 2
        || !conversion) return false;
    vImage_Buffer y = { yBytes, sourceHeight, sourceWidth, CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) };
    vImage_Buffer uv = { uvBytes, (sourceHeight + 1) / 2, (sourceWidth + 1) / 2, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) };
    if (width == sourceWidth && height == sourceHeight) return MVConvertWebM(buffer, &y, &uv, &target, conversion, alpha, unpremultiply, sourceWidth, sourceHeight);
    size_t sourceRowBytes, intermediateLength;
    if (__builtin_mul_overflow(sourceWidth, (size_t)4, &sourceRowBytes) || __builtin_mul_overflow(sourceRowBytes, sourceHeight, &intermediateLength)) return false;
    uint8_t *intermediate = calloc(intermediateLength, 1);
    if (!intermediate) return false;
    vImage_Buffer converted = { intermediate, sourceHeight, sourceWidth, sourceRowBytes };
    bool rendered = MVConvertWebM(buffer, &y, &uv, &converted, conversion, alpha, unpremultiply, sourceWidth, sourceHeight) && vImageScale_ARGB8888(&converted, &target, NULL, kvImageDoNotTile) == kvImageNoError;
    free(intermediate);
    return rendered;
}

CFDataRef MVPixelBufferCreateWebM(CVPixelBufferRef buffer, size_t width, size_t height, size_t bytesPerRow, bool unpremultiply, bool softwareVP9) {
    size_t minimumRow, length;
    if (width == 0 || height == 0 || __builtin_mul_overflow(width, (size_t)4, &minimumRow) || bytesPerRow < minimumRow || __builtin_mul_overflow(bytesPerRow, height, &length) || length > LONG_MAX) return NULL;
    if (CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return NULL;
    uint8_t *output = calloc(length, 1);
    bool rendered = output && MVRenderWebM(buffer, output, width, height, bytesPerRow, unpremultiply, softwareVP9);
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    if (!rendered) {
        free(output);
        return NULL;
    }
    CFDataRef data = CFDataCreateWithBytesNoCopy(NULL, output, (CFIndex)length, kCFAllocatorMalloc);
    if (!data) free(output);
    return data;
}
