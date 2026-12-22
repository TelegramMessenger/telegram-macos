#include <Accelerate/Accelerate.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <dirent.h>
#include <pwd.h>
#include <unistd.h>
#include <limits.h>
#include <stdbool.h>
#include <string.h>
#include <zlib.h>

typedef void (^ImageDecodePDFEntryBody)(CFDataRef key, CGPDFObjectRef object);

vImageConverterRef ImageDecodeCreateDisplayConverter(CGColorSpaceRef source, CGColorSpaceRef destination) {
    CGBitmapInfo info = (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little;
    vImage_CGImageFormat sourceFormat = { 8, 32, source, info, 0, NULL, kCGRenderingIntentDefault };
    vImage_CGImageFormat destinationFormat = { 8, 32, destination, info, 0, NULL, kCGRenderingIntentDefault };
    vImage_Error error = kvImageNoError;
    vImageConverterRef converter = vImageConverter_CreateWithCGImageFormat(&sourceFormat, &destinationFormat, NULL, kvImageNoFlags, &error);
    if (converter && error != kvImageNoError) {
        vImageConverter_Release(converter);
        return NULL;
    }
    return converter;
}

bool ImageDecodeConvertBitmapContextInPlace(vImageConverterRef converter, CGContextRef context) {
    void *data = CGBitmapContextGetData(context);
    size_t width = CGBitmapContextGetWidth(context);
    size_t height = CGBitmapContextGetHeight(context);
    size_t rowBytes = CGBitmapContextGetBytesPerRow(context);
    if (!data || width == 0 || height == 0 || CGBitmapContextGetBitsPerPixel(context) != 32 || rowBytes / 4 < width) return false;
    CGContextFlush(context);
    vImage_Buffer buffer = { data, height, width, rowBytes };
    vImage_Buffer destination = buffer;
    if (vImageConverter_MustOperateOutOfPlace(converter, &buffer, &destination, kvImageNoFlags) != kvImageNoError) return false;
    vImage_Flags flags = width * height > 256 * 256 ? kvImageNoFlags : kvImageDoNotTile;
    return vImageConvert_AnyToAny(converter, &buffer, &destination, NULL, flags) == kvImageNoError;
}

static CFDataRef ImageDecodeCStringCopyBytes(const char *value) {
    if (!value) return NULL;
    size_t length = strlen(value);
    if (length > LONG_MAX) return NULL;
    return CFDataCreate(kCFAllocatorDefault, (const UInt8 *)value, (CFIndex)length);
}

CFDataRef ImageDecodePDFDictionaryCopyName(CGPDFDictionaryRef dictionary, const char *key) {
    const char *value = NULL;
    if (!CGPDFDictionaryGetName(dictionary, key, &value)) return NULL;
    return ImageDecodeCStringCopyBytes(value);
}

CFDataRef ImageDecodePDFArrayCopyName(CGPDFArrayRef array, size_t index) {
    const char *value = NULL;
    if (index >= CGPDFArrayGetCount(array) || !CGPDFArrayGetName(array, index, &value)) return NULL;
    return ImageDecodeCStringCopyBytes(value);
}

CFDataRef ImageDecodePDFObjectCopyName(CGPDFObjectRef object) {
    const char *value = NULL;
    if (!CGPDFObjectGetValue(object, kCGPDFObjectTypeName, &value)) return NULL;
    return ImageDecodeCStringCopyBytes(value);
}

CFDataRef ImageDecodePDFStringCopyBytes(CGPDFStringRef string) {
    const unsigned char *bytes = CGPDFStringGetBytePtr(string);
    size_t length = CGPDFStringGetLength(string);
    if (!bytes || length > LONG_MAX) return NULL;
    return CFDataCreate(kCFAllocatorDefault, bytes, (CFIndex)length);
}

static void ImageDecodePDFApplyEntry(const char *key, CGPDFObjectRef object, void *info) {
    CFDataRef name = ImageDecodeCStringCopyBytes(key);
    if (!name) return;
    ImageDecodePDFEntryBody body = (ImageDecodePDFEntryBody)info;
    body(name, object);
    CFRelease(name);
}

void ImageDecodePDFDictionaryApply(CGPDFDictionaryRef dictionary, void (^body)(CFDataRef key, CGPDFObjectRef object)) {
    CGPDFDictionaryApplyFunction(dictionary, ImageDecodePDFApplyEntry, (void *)body);
}

bool ImageDecodeFlateMeasure(CFDataRef data, size_t offset, size_t limit, size_t *length, size_t *consumed) {
    *length = 0;
    *consumed = 0;
    size_t count = (size_t)CFDataGetLength(data);
    if (offset > count || count - offset > UINT_MAX) return false;
    uint8_t scratch[32768];
    z_stream stream = {0};
    if (inflateInit(&stream) != Z_OK) return false;
    stream.next_in = (Bytef *)CFDataGetBytePtr(data) + offset;
    stream.avail_in = (uInt)(count - offset);
    int status = Z_OK;
    while (status == Z_OK && *length <= limit) {
        stream.next_out = scratch;
        stream.avail_out = sizeof(scratch);
        status = inflate(&stream, Z_NO_FLUSH);
        *length += sizeof(scratch) - stream.avail_out;
    }
    *consumed = count - offset - stream.avail_in;
    inflateEnd(&stream);
    return *length > limit || status == Z_STREAM_END || (status == Z_BUF_ERROR && stream.avail_in == 0);
}

bool ImageDecodeUserHomeIsUnreadable(void) {
    struct passwd *entry = getpwuid(getuid());
    if (!entry || !entry->pw_dir) return false;
    DIR *directory = opendir(entry->pw_dir);
    if (directory) {
        closedir(directory);
        return false;
    }
    return true;
}
